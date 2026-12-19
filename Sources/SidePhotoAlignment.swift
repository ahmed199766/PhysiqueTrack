import ImageIO
import UIKit
import Vision

/// Presentation only: compare directions on-device and never change the stored JPEG.
enum SidePhotoAlignment {
    enum Direction { case left, right }

    struct Evidence {
        let face: Direction?
        let pose: Direction?
    }

    struct Frame: Sendable {
        let image: CGImage
        let orientation: CGImagePropertyOrientation

        init?(_ source: UIImage) {
            guard let image = source.cgImage else { return nil }
            self.image = image
            switch source.imageOrientation {
            case .up: orientation = .up
            case .down: orientation = .down
            case .left: orientation = .left
            case .right: orientation = .right
            case .upMirrored: orientation = .upMirrored
            case .downMirrored: orientation = .downMirrored
            case .leftMirrored: orientation = .leftMirrored
            case .rightMirrored: orientation = .rightMirrored
            @unknown default: return nil
            }
        }
    }

    static func direction(_ offset: CGFloat, minimum: CGFloat) -> Direction? {
        guard offset.isFinite, abs(offset) >= minimum else { return nil }
        return offset < 0 ? .left : .right
    }

    // Compare like with like: the yaw convention need not match pose coordinates.
    // If two complete sources disagree, leave the image as it is.
    static func shouldFlip(before: Evidence, after: Evidence) -> Bool {
        let face = differs(before.face, after.face)
        let pose = differs(before.pose, after.pose)
        if let face, let pose, face != pose { return false }
        return face ?? pose ?? false
    }

    private static func differs(_ before: Direction?, _ after: Direction?) -> Bool? {
        guard let before, let after else { return nil }
        return before != after
    }

    static func shouldFlip(before: Frame, after: Frame) -> Bool {
        guard let a = evidence(before), !Task.isCancelled, let b = evidence(after) else { return false }
        return shouldFlip(before: a, after: b)
    }

    static func analyze(before: Frame, after: Frame) async -> Bool {
        let worker = Task.detached(priority: .userInitiated) { shouldFlip(before: before, after: after) }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func evidence(_ frame: Frame) -> Evidence? {
        let handler = VNImageRequestHandler(cgImage: frame.image, orientation: frame.orientation)
        let faces = VNDetectFaceRectanglesRequest()
        faces.revision = VNDetectFaceRectanglesRequestRevision3
        let body = VNDetectHumanBodyPoseRequest()
        try? handler.perform([faces])
        guard !Task.isCancelled else { return nil }
        try? handler.perform([body])
        guard (faces.results?.count ?? 0) <= 1, (body.results?.count ?? 0) <= 1 else { return nil }

        let face = faces.results?.first.flatMap { face -> Direction? in
            guard face.confidence >= 0.55, let yaw = face.yaw else { return nil }
            return direction(CGFloat(yaw.doubleValue), minimum: 0.30)
        }
        var pose: Direction?
        if let observation = body.results?.first,
           let nose = try? observation.recognizedPoint(.nose),
           let neck = try? observation.recognizedPoint(.neck),
           nose.confidence >= 0.50, neck.confidence >= 0.50 {
            let headHeight = nose.location.y - neck.location.y
            if headHeight >= 0.012 {
                // Nose ahead of neck, relative to the size of the detected head.
                pose = direction(nose.location.x - neck.location.x, minimum: max(0.012, headHeight * 0.25))
            }
        }
        return Evidence(face: face, pose: pose)
    }
}
