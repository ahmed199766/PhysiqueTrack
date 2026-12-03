import Combine
import Foundation
import StoreKit

@MainActor
final class ProAccess: ObservableObject {
    static let productID = "com.physiquetrack.app.pro.lifetime"

    @Published private(set) var unlocked = false
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    private var listener: Task<Void, Never>?

    init() {
        listener = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self, case .verified(let transaction) = update,
                      transaction.productID == Self.productID else { continue }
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
               transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                ownsPro = true
            }
        }
        unlocked = ownsPro
    }

    func loadProduct() async {
        guard product == nil, !busy else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do {
            product = try await Product.products(for: [Self.productID]).first { $0.type == .nonConsumable }
            if product == nil { notice = String(localized: "الشراء غير متاح حالياً. حاول لاحقاً.") }
        } catch {
            notice = String(localized: "تعذّر تحميل بيانات المتجر. حاول مرة ثانية.")
        }
    }

    func buy() async {
        guard let product, !busy, !unlocked else { return }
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

    func exportVideo(photos: [URL], blurFaces: Bool) async throws -> URL {
        await refreshEntitlement()
        guard unlocked else { throw TimelapseError.proRequired }
        let job = Task.detached(priority: .userInitiated) {
            try await TimelapseRenderer.render(photos: photos, blurFaces: blurFaces)
        }
        return try await withTaskCancellationHandler(operation: {
            try await job.value
        }, onCancel: {
            job.cancel()
        })
    }
}
