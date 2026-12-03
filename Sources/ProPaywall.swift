import SwiftUI
import StoreKit

struct ProPaywall: View {
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("ارتقِ بتوثيق تقدمك").font(.largeTitle.bold())
                    Label("فيديو MP4 من صور نفس الزاوية", systemImage: "film")
                    Label("طمس الوجه اختيارياً قبل المشاركة", systemImage: "person.crop.rectangle")
                    Label("تقرير PDF", systemImage: "doc.richtext")
                    Label("فلاتر وإحصائيات Pro", systemImage: "chart.bar.xaxis")
                    Label("تصدير صورة المقارنة", systemImage: "rectangle.split.2x1")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
                #if PHYSIQUE_BETA_PREVIEW
                if pro.betaPreviewAvailable {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("نسخة اختبار داخلية فقط", systemImage: "hammer")
                            .font(.headline)
                        Text("هذا الوضع يفتح الميزات للتجربة دون شراء ولا يحاكي عملية الدفع.")
                            .font(.footnote)
                        Button {
                            Task { await pro.setBetaPreview(!pro.betaPreviewEnabled) }
                        } label: {
                            Text(pro.betaPreviewEnabled ? "إيقاف تجربة Pro" : "تجربة Pro بدون شراء")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("وضع الاختبار غير متاح حتى يتم التحقق من بيئة Sandbox.")
                        .font(.footnote)
                }
                #endif
                if pro.unlocked {
                    Label("Pro مفعّل", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else {
                    ForEach(pro.products, id: \.id) { product in
                        Button {
                            Task { await pro.buy(product) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(planTitle(product)).font(.headline)
                                    Text(planDetail(product)).font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(product.displayPrice).font(.title3.bold())
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(pro.busy)
                    }
                    if pro.busy {
                        ProgressView()
                    } else if pro.products.count < ProAccess.productIDs.count {
                        Button("إعادة تحميل السعر") { Task { await pro.loadProduct() } }
                    }
                    Text("تتجدد الاشتراكات تلقائياً حتى تلغيها. الشراء الدائم دفعة واحدة.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Link("إدارة الاشتراكات", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
                if let notice = pro.notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                }
                Button("استعادة المشتريات") { Task { await pro.restore() } }
                    .disabled(pro.busy)
                NavigationLink("سياسة الخصوصية") { PrivacyNotice() }
                Link("شروط الاستخدام", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("PhysiqueTrack Pro")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("إغلاق") { dismiss() }
            }
        }
        .task {
            #if PHYSIQUE_BETA_PREVIEW
            await pro.checkBetaPreview()
            #endif
            await pro.refreshEntitlement()
            await pro.loadProduct()
        }
    }

    private func planTitle(_ product: Product) -> String {
        switch product.id {
        case ProAccess.monthlyID: return String(localized: "شهري")
        case ProAccess.yearlyID: return String(localized: "سنوي")
        default: return String(localized: "مدى الحياة")
        }
    }

    private func planDetail(_ product: Product) -> String {
        switch product.id {
        case ProAccess.monthlyID: return String(localized: "يتجدد كل شهر")
        case ProAccess.yearlyID: return String(localized: "يتجدد كل سنة")
        default: return String(localized: "دفعة واحدة فقط")
        }
    }
}

struct PrivacyNotice: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("صورك وقياساتك").font(.headline)
                Text("PhysiqueTrack يحفظ صور التطور والقياسات داخل مساحة التطبيق على جهازك. إنشاء الفيديو وكشف الوجوه يتمان على الجهاز. التطبيق لا يرسل هذه البيانات إلى المطوّر ولا يستخدم أدوات تتبّع أو إعلانات.")
                Text("أنت تختار شنو تشارك").font(.headline)
                Text("إذا صدّرت فيديو أو نسخة احتياطية، أنت تختار التطبيق أو المكان اللي يستلمها. تقدر تحذف الصور والقياسات من السجل. النسخ اللي حفظتها خارج التطبيق تديرها من مكان حفظها.")
                Text("النسخ الاحتياطي المشفر").font(.headline)
                Text("النسخ التلقائية تبقى على الجهاز. النسخ اليدوية الجديدة مشفرة بعبارة مرور. لا تحفظ معلومات الصحة الشخصية على iCloud.")
                Text("قفل التطبيق والمشتريات").font(.headline)
                Text("الآيفون يدير Face ID ورمز الدخول. التطبيق يحصل على نتيجة التحقق فقط. Apple تدير الدفع واستعادة المشتريات.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("سياسة الخصوصية")
    }
}
