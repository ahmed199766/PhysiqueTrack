import SwiftUI
import StoreKit

struct ProPaywall: View {
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    @State private var confirmedLifetime: Product?

    private static let subscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    private static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if pro.unlocked {
                    Label("Pro مفعّل", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Color.accentColor)
                }

                if pro.loading || pro.busy {
                    ProgressView().frame(maxWidth: .infinity)
                }

                ForEach(pro.products, id: \.id) { product in
                    if let plan = ProPlan(rawValue: product.id),
                       pro.entitlement.allowsPurchase(plan) {
                        planButton(product, plan: plan)
                    }
                }

                if !pro.loading && pro.products.count < ProAccess.productIDs.count && pro.entitlement != .lifetime {
                    Button("إعادة تحميل السعر") { Task { await pro.loadProducts() } }
                        .disabled(pro.busy)
                }

                if let notice = pro.notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                }

                if pro.entitlement != .lifetime {
                    Text("تتجدد الاشتراكات تلقائياً حتى تلغيها. الشراء الدائم دفعة واحدة.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if pro.hasCurrentSubscription {
                    Text("lifetime.disclosure", tableName: "Commercial")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Button("استعادة المشتريات") { Task { await pro.restore() } }
                        .disabled(pro.busy || pro.loading)
                    Link("إدارة الاشتراكات", destination: Self.subscriptionsURL)
                    NavigationLink("سياسة الخصوصية") { PrivacyNotice() }
                    Link("شروط الاستخدام", destination: Self.termsURL)
                }
                .padding(.vertical, 4)
            }
            .frame(maxWidth: 640)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("PhysiqueTrack Pro")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("إغلاق") { dismiss() }
            }
        }
        .confirmationDialog(
            Text("lifetime.confirm", tableName: "Commercial"),
            isPresented: Binding(get: { confirmedLifetime != nil }, set: { if !$0 { confirmedLifetime = nil } }),
            titleVisibility: .visible,
            presenting: confirmedLifetime
        ) { product in
            Button { Task { await pro.buy(product) } } label: {
                Text("lifetime.continue", tableName: "Commercial")
            }
        } message: { _ in
            Text("lifetime.disclosure", tableName: "Commercial")
        }
        .task {
            await pro.refreshEntitlement()
            await pro.loadProducts()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.largeTitle).foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text("paywall.title", tableName: "Commercial").font(.largeTitle.bold())
            Text("paywall.free", tableName: "Commercial").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 9) {
                feature("preview.video", icon: "film")
                feature("preview.report", icon: "doc.richtext")
                feature("preview.photo", icon: "rectangle.split.2x1")
                feature("preview.analytics", icon: "chart.xyaxis.line")
            }
            .font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
    }

    private func feature(_ title: LocalizedStringKey, icon: String) -> some View {
        Label { Text(title, tableName: "Commercial") } icon: { Image(systemName: icon) }
    }

    private func planButton(_ product: Product, plan: ProPlan) -> some View {
        Button {
            if plan == .lifetime && pro.hasCurrentSubscription {
                confirmedLifetime = product
            } else {
                Task { await pro.buy(product) }
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    planDetail(plan)
                    Spacer(minLength: 20)
                    Text(product.displayPrice).font(.title3.bold()).fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    planDetail(plan)
                    Text(product.displayPrice).font(.title3.bold())
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .disabled(!pro.allowsPurchase(plan))
    }

    private func planDetail(_ plan: ProPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                switch plan {
                case .monthly: Text("شهري")
                case .yearly: Text("سنوي")
                case .lifetime: Text("مدى الحياة")
                }
            }
            .font(.headline)
            Group {
                switch plan {
                case .monthly: Text("plan.monthly", tableName: "Commercial")
                case .yearly: Text("plan.yearly", tableName: "Commercial")
                case .lifetime: Text("plan.lifetime", tableName: "Commercial")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if plan == .yearly {
                Text("plan.recommended", tableName: "Commercial").font(.caption.bold())
                if let savings = pro.yearlySavings {
                    Text("Save \(savings.formatted(.percent.precision(.fractionLength(0...1)))) versus monthly", tableName: "Commercial")
                        .font(.caption)
                }
            }
        }
    }
}
