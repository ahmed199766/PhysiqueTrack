import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import UIKit
import Vision

/// Reference analysis and live camera frames stay on the device and are never saved here.
final class CameraPoseGuidance: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Sample: Equatable {
        let time: TimeInterval
        let error: Double?
    }

    private typealias Joint = VNHumanBodyPoseObservation.JointName
    let queue = DispatchQueue(label: "com.physiquetrack.pose", qos: .userInitiated)
    private var reference: [Joint: CGPoint]?
    private var angle: PhotoAngle = .front
    private var lastFrame: TimeInterval = 0
    private var report: ((Sample) -> Void)?

    func setReference(_ image: UIImage?, angle: PhotoAngle, report: @escaping (Sample) -> Void) {
        let cgImage = image?.cgImage
        queue.async {
            self.angle = angle
            self.report = report
            self.lastFrame = 0
            self.reference = nil
            if let cgImage {
                self.reference = Self.points(in: VNImageRequestHandler(cgImage: cgImage, orientation: .up),
                                             width: cgImage.width, height: cgImage.height, angle: angle)
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let reference, let report, now - lastFrame >= 0.2 else { return }
        lastFrame = now
        var error: Double?
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
           let live = Self.points(in: VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up),
                                  width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  angle: angle) {
            let shared = reference.keys.filter { live[$0] != nil }
            let shoulders: Set<Joint> = [.leftShoulder, .rightShoulder]
            let hips: Set<Joint> = [.leftHip, .rightHip]
            let sharedJoints = Set(shared)
            if shared.count >= 4, !shoulders.isDisjoint(with: sharedJoints), !hips.isDisjoint(with: sharedJoints) {
                let distances = shared.compactMap { joint -> Double? in
                    guard let a = reference[joint], let b = live[joint] else { return nil }
                    return Double(hypot((a.x - b.x) * 0.75, a.y - b.y))
                }
                if let worst = distances.max() {
                    error = max(distances.reduce(0, +) / Double(distances.count), worst * 0.5)
                }
                // For side photos, don't confirm if head direction is unknown or opposite.
                if angle == .side {
                    if let rn = reference[.nose], let rc = reference[.neck], let ln = live[.nose], let lc = live[.neck],
                       abs(rn.x - rc.x) > 0.01, abs(ln.x - lc.x) > 0.01 {
                        if (rn.x - rc.x) * (ln.x - lc.x) < 0 { error = nil }
                    } else {
                        error = nil
                    }
                }
            }
        }
        let sample = Sample(time: now, error: error)
        DispatchQueue.main.async { report(sample) }
    }

    private static func points(in handler: VNImageRequestHandler, width: Int, height: Int,
                               angle: PhotoAngle) -> [Joint: CGPoint]? {
        guard width > 0, height > 0 else { return nil }
        let request = VNDetectHumanBodyPoseRequest()
        guard (try? handler.perform([request])) != nil,
              let observations = request.results, observations.count == 1,
              let observed = try? observations[0].recognizedPoints(.all) else { return nil }
        let aspect = CGFloat(width) / CGFloat(height)
        let sx = max(1, aspect / 0.75), sy = max(1, 0.75 / aspect)
        var joints: [Joint] = [.neck, .root, .leftShoulder, .rightShoulder, .leftHip, .rightHip]
        if angle == .side { joints.append(.nose) }

        var result: [Joint: CGPoint] = [:]
        for joint in joints {
            if let point = observed[joint], point.confidence >= 0.45 {
                result[joint] = CGPoint(x: (point.location.x - 0.5) * sx + 0.5,
                                        y: (point.location.y - 0.5) * sy + 0.5)
            }
        }
        return result.count >= 4 ? result : nil
    }
}

struct CameraAlignmentGate {
    private var stableSince: TimeInterval?
    private var previousTime: TimeInterval?
    private(set) var isAligned = false

    mutating func reset() {
        stableSince = nil
        previousTime = nil
        isAligned = false
    }

    /// Returns true once on entering a continuously aligned pose, never from a single frame.
    mutating func update(_ sample: CameraPoseGuidance.Sample) -> Bool {
        if let previousTime, sample.time - previousTime > 0.55 { reset() }
        previousTime = sample.time
        guard let error = sample.error else {
            reset()
            return false
        }
        if isAligned && error <= 0.055 { return false }
        if error > 0.035 {
            isAligned = false
            stableSince = nil
            return false
        }
        if stableSince == nil { stableSince = sample.time }
        if let stableSince, sample.time - stableSince >= 0.85 {
            isAligned = true
            return true
        }
        return false
    }
}
