import XCTest
@testable import PhysiqueTrack

final class CommercialEntitlementTests: XCTestCase {
    func testFreeAndEqualEntitlements() {
        XCTAssertEqual(ProEntitlement.resolve([]), .free)
        for plan in ProPlan.allCases {
            XCTAssertTrue(ProEntitlement.resolve([plan]).unlocked)
        }
    }

    func testLifetimeTakesPriorityAndPreventsDuplicatePurchases() {
        XCTAssertEqual(ProEntitlement.resolve([.lifetime, .yearly, .monthly]), .lifetime)
        for plan in ProPlan.allCases { XCTAssertFalse(ProEntitlement.lifetime.allowsPurchase(plan)) }
        XCTAssertFalse(ProEntitlement.subscription(.monthly).allowsPurchase(.yearly))
        XCTAssertTrue(ProEntitlement.subscription(.monthly).allowsPurchase(.lifetime))
    }

    func testLocalizedSavingsInput() {
        let savings = ProEntitlement.yearlySavings(monthly: Decimal(string: "2.99")!, yearly: Decimal(string: "19.99")!)
        XCTAssertNotNil(savings)
        XCTAssertGreaterThan(savings ?? 0, Decimal(string: "0.44")!)
        XCTAssertLessThan(savings ?? 1, Decimal(string: "0.45")!)
        XCTAssertNil(ProEntitlement.yearlySavings(monthly: 0, yearly: 12))
        XCTAssertNil(ProEntitlement.yearlySavings(monthly: 1, yearly: 12))
        XCTAssertNil(ProEntitlement.yearlySavings(monthly: 1, yearly: 20))
    }
}
