import SwiftUI

struct ProPaywall: View {
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "film.stack")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("حوّل تقدمك إلى فيديو").font(.largeTitle.bold())
                Label("فيديو MP4 من صور نفس الزاوية", systemImage: "film")
                Label("طمس الوجه اختيارياً قبل المشاركة", systemImage: "person.crop.rectangle")
                Text("فتح دائم للميزات بشراء مرة واحدة.")
                    .foregroundStyle(.secondary)
                if pro.unlocked {
                    Label("Pro مفعّل", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else if let product = pro.product {
                    Button {
                        Task { await pro.buy() }
                    } label: {
                        Text("فتح Pro بـ \(product.displayPrice)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pro.busy)
                } else if pro.busy {
                    ProgressView()
                } else {
                    Button("إعادة تحميل السعر") { Task { await pro.loadProduct() } }
                }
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
        .task { await pro.loadProduct() }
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
                Text("قفل التطبيق والمشتريات").font(.headline)
                Text("الآيفون يدير Face ID ورمز الدخول. التطبيق يحصل على نتيجة التحقق فقط. Apple تدير الدفع واستعادة المشتريات.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("سياسة الخصوصية")
    }
}
