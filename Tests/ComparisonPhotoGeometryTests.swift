import XCTest
@testable import PhysiqueTrack

final class ComparisonPhotoGeometryTests: XCTestCase {
    typealias G = ComparisonPhotoGeometry

    func testMatchesTorsoSizeAndNeckWithoutStretching() {
        let before = torso(neck: CGPoint(x: 0.46, y: 0.72), hipY: 0.36)
        let after = torso(neck: CGPoint(x: 0.53, y: 0.65), hipY: 0.35)
        let g = G.match(before, after, mirrored: false, allowArmFallback: false)
        XCTAssertEqual(g.scale, 1.2, accuracy: 0.0001)
        XCTAssertEqual(g.x, -0.076, accuracy: 0.0001)
        XCTAssertEqual(g.y, -0.04, accuracy: 0.0001)
    }

    func testSameSizeAndCenterAreNotChanged() {
        let p = torso(neck: CGPoint(x: 0.50, y: 0.70), hipY: 0.35)
        XCTAssertEqual(G.match(p, p, mirrored: false, allowArmFallback: true), G())
    }

    func testMirroringUsesReflectedAnchorAndPreservesFallback() {
        let before = torso(neck: CGPoint(x: 0.46, y: 0.70), hipY: 0.35)
        let after = torso(neck: CGPoint(x: 0.54, y: 0.70), hipY: 0.35)
        XCTAssertEqual(G.match(before, after, mirrored: true, allowArmFallback: false), G(mirrored: true))
        let missing = G.Pose(aspect: 0.75, neck: nil, leftShoulder: nil, rightShoulder: nil, hip: nil, leftElbow: nil, rightElbow: nil)
        XCTAssertEqual(G.match(before, missing, mirrored: true, allowArmFallback: true), G(mirrored: true))
    }

    func testAspectFillProjectsLandmarksIntoTheSameCanvas() {
        let p = G.inViewport(CGPoint(x: 0.4, y: 0.75), imageAspect: 1.5)
        XCTAssertEqual(p.x, 0.30, accuracy: 0.0001)
        XCTAssertEqual(p.y, 0.25, accuracy: 0.0001)
    }

    func testCroppedBackCanUseBothUpperArmsButNotOne() {
        let a = arms(elbowSpan: 0.24)
        let b = arms(elbowSpan: 0.20)
        XCTAssertEqual(G.match(a, b, mirrored: false, allowArmFallback: true).scale, 1.2, accuracy: 0.0001)
        XCTAssertEqual(G.match(a, arms(elbowSpan: 0.20, missingRight: true), mirrored: false, allowArmFallback: true), G())
        XCTAssertEqual(G.match(a, b, mirrored: false, allowArmFallback: false), G())
    }

    func testImplausibleTorsoRatioLeavesOriginalPresentation() {
        let a = torso(neck: CGPoint(x: 0.50, y: 0.77), hipY: 0.24)
        let b = torso(neck: CGPoint(x: 0.50, y: 0.70), hipY: 0.53)
        XCTAssertEqual(G.match(a, b, mirrored: false, allowArmFallback: true), G())
    }

    private func torso(neck: CGPoint, hipY: CGFloat) -> G.Pose {
        G.Pose(aspect: 0.75, neck: neck, leftShoulder: nil, rightShoulder: nil,
               hip: CGPoint(x: neck.x, y: hipY), leftElbow: nil, rightElbow: nil)
    }

    private func arms(elbowSpan: CGFloat, missingRight: Bool = false) -> G.Pose {
        G.Pose(aspect: 0.75, neck: CGPoint(x: 0.50, y: 0.65),
               leftShoulder: CGPoint(x: 0.40, y: 0.60), rightShoulder: CGPoint(x: 0.60, y: 0.60), hip: nil,
               leftElbow: CGPoint(x: 0.40 - elbowSpan, y: 0.60 - elbowSpan / 2),
               rightElbow: missingRight ? nil : CGPoint(x: 0.60 + elbowSpan, y: 0.60 - elbowSpan / 2))
    }
}
