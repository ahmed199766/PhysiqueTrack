import UIKit
import XCTest
@testable import PhysiqueTrack

final class SidePhotoAlignmentTests: XCTestCase {
    private typealias A = SidePhotoAlignment

    func testMatchingAndOppositeDirections() {
        let left = A.Evidence(face: .left, pose: .left)
        XCTAssertFalse(A.shouldFlip(before: left, after: left))
        XCTAssertTrue(A.shouldFlip(before: left, after: .init(face: .right, pose: .right)))
        XCTAssertTrue(A.shouldFlip(before: .init(face: .right, pose: .right), after: left))
    }

    func testDirectionRequiresConfidenceAndComparableEvidence() {
        XCTAssertNil(A.direction(0.004, minimum: 0.012))
        XCTAssertNil(A.direction(.nan, minimum: 0.012))
        XCTAssertEqual(A.direction(-0.04, minimum: 0.012), .left)
        XCTAssertEqual(A.direction(0.04, minimum: 0.012), .right)
        XCTAssertFalse(A.shouldFlip(before: .init(face: .left, pose: nil), after: .init(face: nil, pose: .right)))
    }

    func testPoseFallbackAndDisagreement() {
        XCTAssertTrue(A.shouldFlip(before: .init(face: nil, pose: .left), after: .init(face: .right, pose: .right)))
        XCTAssertFalse(A.shouldFlip(before: .init(face: .left, pose: .left), after: .init(face: .right, pose: .left)))
    }

    func testNoSubjectDoesNotTransform() throws {
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 240)).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 180, height: 240))
        }
        let frame = try XCTUnwrap(A.Frame(blank))
        XCTAssertFalse(A.shouldFlip(before: frame, after: frame))
        let mirrored = UIImage(cgImage: try XCTUnwrap(blank.cgImage), scale: 1, orientation: .rightMirrored)
        XCTAssertEqual(A.Frame(mirrored)?.orientation, .rightMirrored)
    }
}
