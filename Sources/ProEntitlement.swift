import Foundation

enum ProPlan: String, CaseIterable {
    case monthly = "com.physiquetrack.app.pro.monthly"
    case yearly = "com.physiquetrack.app.pro.yearly"
    case lifetime = "com.physiquetrack.app.pro.lifetime"

    var isSubscription: Bool { self != .lifetime }
}

enum ProEntitlement: Equatable {
    case free
    case subscription(ProPlan)
    case lifetime

    var unlocked: Bool { self != .free }

    // Candidates come from verified StoreKit current entitlements only.
    static func resolve(_ candidates: Set<ProPlan>) -> Self {
        if candidates.contains(.lifetime) { return .lifetime }
        if candidates.contains(.yearly) { return .subscription(.yearly) }
        if candidates.contains(.monthly) { return .subscription(.monthly) }
        return .free
    }

    func allowsPurchase(_ plan: ProPlan) -> Bool {
        switch self {
        case .free: return true
        case .subscription: return plan == .lifetime
        case .lifetime: return false
        }
    }

    static func yearlySavings(monthly: Decimal, yearly: Decimal) -> Decimal? {
        guard monthly > 0, yearly > 0 else { return nil }
        let annualized = monthly * 12
        guard yearly < annualized else { return nil }
        return (annualized - yearly) / annualized
    }
}
