import UIKit
import Vision

/// A uniform presentation transform. Never resizes or writes a saved photo.
struct ComparisonPhotoGeometry: Equatable, Sendable {
    var mirrored = false
    var scale: CGFloat = 1
    var x: CGFloat = 0
    var y: CGFloat = 0

    static let viewportAspect: CGFloat = 0.75

    struct Pose {
        let aspect: CGFloat
        let neck: CGPoint?
        let leftShoulder: CGPoint?
        let rightShoulder: CGPoint?
        let hip: CGPoint?
        let leftElbow: CGPoint?
        let rightElbow: CGPoint?
    }

    // Vision uses a lower-left origin. Convert to the centered 3:4 SwiftUI aspect-fill
    // viewport before measuring: equally framed bodies can have different image sizes.
    static func inViewport(_ point: CGPoint, imageAspect: CGFloat) -> CGPoint {
        CGPoint(x: 0.5 + (point.x - 0.5) * max(1, imageAspect / viewportAspect),
                y: 0.5 - (point.y - 0.5) * max(1, viewportAspect / imageAspect))
    }

    static func match(_ before: Pose, _ after: Pose, mirrored: Bool, allowArmFallback: Bool) -> Self {
        var result = Self(mirrored: mirrored)
        guard before.aspect.isFinite, after.aspect.isFinite,
              before.aspect > 0, after.aspect > 0 else { return result }
        func pt(_ point: CGPoint?, _ pose: Pose, reflected: Bool = false) -> CGPoint? {
            guard let point, point.x.isFinite, point.y.isFinite else { return nil }
            let p = inViewport(point, imageAspect: pose.aspect)
            return reflected ? CGPoint(x: 1 - p.x, y: p.y) : p
        }
        func center(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
            guard let a, let b else { return nil }
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        let leftA = pt(before.leftShoulder, before), rightA = pt(before.rightShoulder, before)
        let leftB = pt(after.leftShoulder, after, reflected: mirrored)
        let rightB = pt(after.rightShoulder, after, reflected: mirrored)
        let anchors: (CGPoint?, CGPoint?)
        if let a = pt(before.neck, before), let b = pt(after.neck, after, reflected: mirrored) {
            anchors = (a, b)
        } else {
            anchors = (center(leftA, rightA), center(leftB, rightB))
        }
        guard let a = anchors.0, let b = anchors.1 else { return result }
        var ratio: CGFloat?
        if let hipA = pt(before.hip, before), let hipB = pt(after.hip, after, reflected: mirrored) {
            let hA = hipA.y - a.y, hB = hipB.y - b.y
            // Scale by torso height, not shoulder/waist width (which can actually change).
            if hA >= 0.12, hB >= 0.12,
               abs(hipA.x - a.x) < hA * 0.50, abs(hipB.x - b.x) < hB * 0.50 {
                ratio = hA / hB
            }
        }
        if ratio == nil && allowArmFallback && !mirrored {
            // In cropped front/back shots, compare upper-arm lengths only if BOTH
            // sides point in the same direction and agree on the scale.
            func armRatio(_ sA: CGPoint?, _ eA: CGPoint?, _ sB: CGPoint?, _ eB: CGPoint?) -> CGFloat? {
                guard let sA, let eA, let sB, let eB else { return nil }
                let ax = (eA.x - sA.x) * viewportAspect, ay = eA.y - sA.y
                let bx = (eB.x - sB.x) * viewportAspect, by = eB.y - sB.y
                let lenA = hypot(ax, ay), lenB = hypot(bx, by)
                guard lenA >= 0.055, lenB >= 0.055, (ax * bx + ay * by) / (lenA * lenB) > 0.97 else { return nil }
                return lenA / lenB
            }
            if let l = armRatio(leftA, pt(before.leftElbow, before), leftB, pt(after.leftElbow, after)),
               let r = armRatio(rightA, pt(before.rightElbow, before), rightB, pt(after.rightElbow, after)),
               abs(l - r) <= 0.10 {
                ratio = (l + r) / 2
            }
        }

        guard let ratio, (0.72...1.38).contains(ratio) else { return result }
        let scale = abs(ratio - 1) < 0.012 ? 1 : ratio
        let dx = a.x - (0.5 + (b.x - 0.5) * scale)
        let dy = a.y - (0.5 + (b.y - 0.5) * scale)
        guard abs(dx) <= 0.22, abs(dy) <= 0.22 else { return result }
        result.scale = scale
        result.x = abs(dx) < 0.006 ? 0 : dx
        result.y = abs(dy) < 0.006 ? 0 : dy
        return result
    }

    static func analyze(before: SidePhotoAlignment.Frame, after: SidePhotoAlignment.Frame, side: Bool) async -> Self {
        let worker = Task.detached(priority: .userInitiated) {
            let mirrored = side && SidePhotoAlignment.shouldFlip(before: before, after: after)
            guard !Task.isCancelled, let a = pose(before), !Task.isCancelled, let b = pose(after) else {
                return Self(mirrored: mirrored)
            }
            return match(a, b, mirrored: mirrored, allowArmFallback: !side)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func pose(_ frame: SidePhotoAlignment.Frame) -> Pose? {
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: frame.image, orientation: frame.orientation)
        guard (try? handler.perform([request])) != nil, let observations = request.results,
              observations.count == 1, let points = try? observations[0].recognizedPoints(.all) else { return nil }
        func point(_ joint: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = points[joint], p.confidence >= 0.45, (0.015...0.985).contains(p.location.y),
                  (0.015...0.985).contains(p.location.x) else { return nil }
            return p.location
        }
        let rotate: Bool
        switch frame.orientation {
        case .left, .right, .leftMirrored, .rightMirrored: rotate = true
        default: rotate = false
        }
        let rawAspect = CGFloat(frame.image.width) / CGFloat(frame.image.height)
        let hip: CGPoint?
        if let l = point(.leftHip), let r = point(.rightHip) {
            hip = CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2)
        } else {
            hip = point(.root)
        }
        return Pose(aspect: rotate ? 1 / rawAspect : rawAspect,
                    neck: point(.neck), leftShoulder: point(.leftShoulder), rightShoulder: point(.rightShoulder),
                    hip: hip, leftElbow: point(.leftElbow), rightElbow: point(.rightElbow))
    }
}


struct ComparisonFramingAdjustment: Equatable {
    var zoom: Double = 1
    var x: Double = 0
    var y: Double = 0

    func applying(to auto: ComparisonPhotoGeometry) -> ComparisonPhotoGeometry {
        let z = CGFloat(min(2, max(0.5, zoom)))
        return ComparisonPhotoGeometry(mirrored: auto.mirrored, scale: auto.scale * z,
                                       x: auto.x * z + CGFloat(x), y: auto.y * z + CGFloat(y))
    }
}
