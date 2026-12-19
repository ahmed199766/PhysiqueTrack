import Combine
import Foundation
import StoreKit

@MainActor
final class ProAccess: ObservableObject {
    static let productIDs = ProPlan.allCases.map(\.rawValue)
    @Published private(set) var entitlement: ProEntitlement = .free
    @Published private(set) var products: [Product] = []
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published private(set) var pendingPlan: ProPlan?
    @Published private(set) var notice: String?
    @Published private(set) var hasCurrentSubscription = false
    private var listener: Task<Void, Never>?
    private var expiryCheck: Task<Void, Never>?
    private var revision = 0

    var unlocked: Bool { entitlement.unlocked }

    init() {
        listener = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self, case .verified(let transaction) = update,
                      let plan = ProPlan(rawValue: transaction.productID) else { continue }
                if self.pendingPlan == plan {
                    self.pendingPlan = nil
                    self.notice = nil
                }
                await self.refreshEntitlement()
                await transaction.finish()
            }
        }
    }

    deinit {
        listener?.cancel()
        expiryCheck?.cancel()
    }

    func refreshEntitlement() async {
        revision += 1
        let thisRevision = revision
        var candidates: Set<ProPlan> = []
        var dates: [Date] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  let plan = ProPlan(rawValue: transaction.productID),
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  transaction.productType == (plan.isSubscription ? .autoRenewable : .nonConsumable) else { continue }
            // StoreKit includes current subscriptions in billing grace. Do not
            // reject those based on original expirationDate, which can be past.
            candidates.insert(plan)
            if plan.isSubscription, let date = transaction.expirationDate { dates.append(date) }
        }
        guard revision == thisRevision, !Task.isCancelled else { return }
        entitlement = .resolve(candidates)
        hasCurrentSubscription = candidates.contains { $0.isSubscription }
        if let plan = pendingPlan, candidates.contains(plan) { pendingPlan = nil }
        expiryCheck?.cancel()
        if let date = dates.min() {
            let delay = date > Date() ? min(3600, date.timeIntervalSinceNow + 1) : 60
            expiryCheck = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: UInt64(max(1, delay) * 1_000_000_000)) }
                catch { return }
                await self?.refreshEntitlement()
            }
        }
    }

    func allowsPurchase(_ plan: ProPlan) -> Bool {
        !busy && !loading && !blockedByPending(plan) && entitlement.allowsPurchase(plan)
    }

    private func blockedByPending(_ plan: ProPlan) -> Bool {
        guard let pendingPlan else { return false }
        return pendingPlan == plan || (pendingPlan.isSubscription && plan.isSubscription)
    }

    func loadProducts() async {
        guard !loading, !busy else { return }
        loading = true
        notice = nil
        defer { loading = false }
        do {
            let available = try await Product.products(for: Self.productIDs).filter(Self.validProduct)
            let groups = Set(available.compactMap { $0.subscription?.subscriptionGroupID })
            products = Self.productIDs.compactMap { id in
                available.first { $0.id == id && ($0.type != .autoRenewable || groups.count == 1) }
            }
            if products.count < Self.productIDs.count {
                notice = String(localized: "بعض خطط الشراء غير متاحة من المتجر.")
            }
        } catch {
            products = []
            notice = String(localized: "تعذّر تحميل بيانات المتجر. حاول مرة ثانية.")
        }
    }

    func buy(_ product: Product) async {
        guard let plan = ProPlan(rawValue: product.id), allowsPurchase(plan),
              products.contains(where: { $0.id == product.id }), Self.validProduct(product) else { return }
        busy = true
        notice = nil
        defer { busy = false }
        await refreshEntitlement()
        guard entitlement.allowsPurchase(plan), !blockedByPending(plan) else { return }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                guard transaction.productID == product.id else {
                    notice = String(localized: "تعذّر التحقق من الشراء.")
                    return
                }
                await refreshEntitlement()
                await transaction.finish()
            case .success(.unverified):
                notice = String(localized: "تعذّر التحقق من الشراء.")
            case .pending:
                pendingPlan = plan
                notice = String(localized: "الشراء بانتظار الموافقة.")
            case .userCancelled:
                break
            @unknown default:
                notice = String(localized: "تعذّر إكمال الشراء. حاول مرة ثانية.")
            }
        } catch {
            notice = String(localized: "تعذّر إكمال الشراء. حاول مرة ثانية.")
        }
    }

    func restore() async {
        guard !busy, !loading else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            if !unlocked {
                notice = pendingPlan == nil
                    ? String(localized: "ما لقينا شراء Pro لهذا الحساب.")
                    : String(localized: "الشراء بانتظار الموافقة.")
            }
        } catch {
            notice = String(localized: "تعذّرت استعادة المشتريات. حاول مرة ثانية.")
        }
    }

    private static func validProduct(_ product: Product) -> Bool {
        guard let plan = ProPlan(rawValue: product.id) else { return false }
        if plan == .lifetime { return product.type == .nonConsumable }
        guard product.type == .autoRenewable, let period = product.subscription?.subscriptionPeriod,
              period.value == 1 else { return false }
        return period.unit == (plan == .monthly ? .month : .year)
    }

    var yearlySavings: Decimal? {
        guard let monthly = products.first(where: { $0.id == ProPlan.monthly.rawValue }),
              let yearly = products.first(where: { $0.id == ProPlan.yearly.rawValue }),
              monthly.priceFormatStyle.currencyCode == yearly.priceFormatStyle.currencyCode else { return nil }
        return ProEntitlement.yearlySavings(monthly: monthly.price, yearly: yearly.price)
    }
}
