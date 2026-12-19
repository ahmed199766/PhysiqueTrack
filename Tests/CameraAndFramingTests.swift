import AVFoundation
import XCTest
@testable import PhysiqueTrack

final class CameraAndFramingTests: XCTestCase {
    func testThreeCuePatternsHaveDistinctLengthsAndPlayableWAV() throws {
        let start = try AVAudioPlayer(data: CameraController.wave(for: .start))
        let near = try AVAudioPlayer(data: CameraController.wave(for: .near))
        let matched = try AVAudioPlayer(data: CameraController.wave(for: .matched))
        XCTAssertEqual(start.duration, 0.23, accuracy: 0.001)
        XCTAssertEqual(near.duration, 0.36, accuracy: 0.001)
        XCTAssertEqual(matched.duration, 0.84, accuracy: 0.001)
    }

    func testAlignmentRequiresMultipleSteadySamplesAndResetsOnMissingPose() {
        var gate = CameraAlignmentGate()
        for time in [1.0, 1.2, 1.4, 1.6, 1.8] {
            XCTAssertFalse(gate.update(.init(time: time, error: 0.02)))
        }
        XCTAssertTrue(gate.update(.init(time: 2.0, error: 0.02)))
        XCTAssertTrue(gate.isAligned)
        XCTAssertFalse(gate.update(.init(time: 2.2, error: nil)))
        XCTAssertFalse(gate.isAligned)
    }

    func testManualFramingComposesWithAutomaticWithoutChangingMirror() {
        let auto = ComparisonPhotoGeometry(mirrored: true, scale: 1.2, x: -0.08, y: 0.05)
        let manual = ComparisonFramingAdjustment(zoom: 0.8, x: 0.10, y: -0.05).applying(to: auto)
        XCTAssertTrue(manual.mirrored)
        XCTAssertEqual(manual.scale, 0.96, accuracy: 0.00001)
        XCTAssertEqual(manual.x, 0.036, accuracy: 0.00001)
        XCTAssertEqual(manual.y, -0.01, accuracy: 0.00001)
        XCTAssertEqual(ComparisonFramingAdjustment().applying(to: auto), auto)
    }
}
