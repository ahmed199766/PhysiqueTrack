import Combine
import Foundation
import StoreKit

@MainActor
final class ProAccess: ObservableObject {
    static let lifetimeID = "com.physiquetrack.app.pro.lifetime"
    static let monthlyID = "com.physiquetrack.app.pro.monthly"
    static let yearlyID = "com.physiquetrack.app.pro.yearly"
    static let productIDs = [monthlyID, yearlyID, lifetimeID]

    private static func validProduct(_ product: Product) -> Bool {
        switch product.id {
        case lifetimeID: return product.type == .nonConsumable
        case monthlyID: return product.type == .autoRenewable && product.subscription?.subscriptionPeriod.unit == .month && product.subscription?.subscriptionPeriod.value == 1
        case yearlyID: return product.type == .autoRenewable && product.subscription?.subscriptionPeriod.unit == .year && product.subscription?.subscriptionPeriod.value == 1
        default: return false
        }
    }

    @Published private(set) var unlocked = false
    #if PHYSIQUE_BETA_PREVIEW
    @Published private(set) var betaPreviewAvailable = false
    @Published private(set) var betaPreviewEnabled = false

    func checkBetaPreview() async {
        do {
            let result = try await AppTransaction.shared
            if case .verified(let transaction) = result, transaction.environment == .sandbox {
                betaPreviewAvailable = true
            } else {
                betaPreviewAvailable = false
                betaPreviewEnabled = false
            }
        } catch {
            betaPreviewAvailable = false
            betaPreviewEnabled = false
        }
    }

    func setBetaPreview(_ enabled: Bool) async {
        await checkBetaPreview()
        betaPreviewEnabled = enabled && betaPreviewAvailable
        await refreshEntitlement()
    }
    #endif
    @Published private(set) var products: [Product] = []
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    private var listener: Task<Void, Never>?

    init() {
        listener = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self, case .verified(let transaction) = update,
                      Self.productIDs.contains(transaction.productID) else { continue }
                await self.refreshEntitlement()
                await transaction.finish()
            }
        }
        Task { [weak self] in await self?.refreshEntitlement() }
    }

    deinit { listener?.cancel() }

    func refreshEntitlement() async {
        var ownsPro = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               Self.productIDs.contains(transaction.productID),
               transaction.revocationDate == nil {
                ownsPro = true
            }
        }
        #if PHYSIQUE_BETA_PREVIEW
        unlocked = ownsPro || (betaPreviewEnabled && betaPreviewAvailable)
        #else
        unlocked = ownsPro
        #endif
    }

    func loadProduct() async {
        guard !busy else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            let available = try await Product.products(for: Self.productIDs).filter { Self.validProduct($0) }
            products = Self.productIDs.compactMap { id in available.first { $0.id == id } }
            if products.count < Self.productIDs.count {
                let missing = Self.productIDs.filter { id in !products.contains(where: { $0.id == id }) }
                notice = String(localized: "بعض خطط الشراء غير متاحة من المتجر.") + "\n" + missing.joined(separator: "\n")
            }
        } catch {
            notice = String(localized: "تعذّر تحميل بيانات المتجر. حاول مرة ثانية.")
        }
    }

    func buy(_ product: Product) async {
        await refreshEntitlement()
        guard Self.validProduct(product), products.contains(where: { $0.id == product.id }), !busy, !unlocked else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refreshEntitlement()
                await transaction.finish()
            case .success(.unverified):
                notice = String(localized: "تعذّر التحقق من الشراء.")
            case .pending:
                notice = String(localized: "الشراء بانتظار الموافقة.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            notice = String(localized: "تعذّر إكمال الشراء. حاول مرة ثانية.")
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            if !unlocked { notice = String(localized: "ما لقينا شراء Pro لهذا الحساب.") }
        } catch {
            notice = String(localized: "تعذّرت استعادة المشتريات. حاول مرة ثانية.")
        }
    }

    func exportVideo(photos: [URL], blurFaces: Bool, secondsPerPhoto: Double = 0.5) async throws -> URL {
        await refreshEntitlement()
        guard unlocked else { throw TimelapseError.proRequired }
        let job = Task.detached(priority: .userInitiated) {
            try await TimelapseRenderer.render(photos: photos, blurFaces: blurFaces, secondsPerPhoto: secondsPerPhoto)
        }
        return try await withTaskCancellationHandler(operation: {
            try await job.value
        }, onCancel: {
            job.cancel()
        })
    }
}
