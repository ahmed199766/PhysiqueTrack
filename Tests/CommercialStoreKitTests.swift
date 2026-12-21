import StoreKit
import StoreKitTest
import XCTest
@testable import PhysiqueTrack

final class CommercialStoreKitTests: XCTestCase {
    private func testSession() throws -> SKTestSession {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PhysiqueTrack", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    @MainActor
    func testLoadsAllThreeProductsWithCorrectTypes() async throws {
        let session = try testSession()
        defer { session.clearTransactions() }
        let pro = ProAccess()
        await pro.loadProducts()
        XCTAssertEqual(Set(pro.products.map(\.id)), Set(ProPlan.allCases.map(\.rawValue)))
    }

    @MainActor
    func testMonthlyRenewalExpiryThenAnnualAndLifetimeEntitlements() async throws {
        let session = try testSession()
        defer { session.clearTransactions() }
        let pro = ProAccess()
        await pro.refreshEntitlement()
        XCTAssertFalse(pro.unlocked)
        try session.buyProduct(productIdentifier: ProPlan.monthly.rawValue)
        await assertEntitlement(.subscription(.monthly), in: pro)
        try session.forceRenewalOfSubscription(productIdentifier: ProPlan.monthly.rawValue)
        await assertEntitlement(.subscription(.monthly), in: pro)
        try session.expireSubscription(productIdentifier: ProPlan.monthly.rawValue)
        await assertEntitlement(.free, in: pro)
        try session.buyProduct(productIdentifier: ProPlan.yearly.rawValue)
        await assertEntitlement(.subscription(.yearly), in: pro)
        try session.buyProduct(productIdentifier: ProPlan.lifetime.rawValue)
        await assertEntitlement(.lifetime, in: pro)
        XCTAssertTrue(pro.hasCurrentSubscription)
        let freshAccess = ProAccess()
        await assertEntitlement(.lifetime, in: freshAccess)
        let purchase = try XCTUnwrap(session.allTransactions().last { $0.productIdentifier == ProPlan.lifetime.rawValue })
        try session.refundTransaction(identifier: purchase.identifier)
        await assertEntitlement(.subscription(.yearly), in: pro)
    }

    @MainActor
    private func assertEntitlement(_ expected: ProEntitlement, in pro: ProAccess, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<20 {
            await pro.refreshEntitlement()
            if pro.entitlement == expected { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        XCTAssertEqual(pro.entitlement, expected, file: file, line: line)
    }
}
