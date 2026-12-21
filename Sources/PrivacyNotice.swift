import SwiftUI

struct PrivacyNotice: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("صورك وقياساتك").font(.headline)
                Text("PhysiqueTrack stores your progress photos and measurements on this device. The app does not send them to the developer or use ads or trackers.", tableName: "FreePrivacy")
                Text("أنت تختار شنو تشارك").font(.headline)
                Text("You choose where to save an exported backup. You can delete photos and measurements from your history. To delete a backup you exported, use the location where you saved it.", tableName: "FreePrivacy")
                Text("النسخ الاحتياطي المشفر").font(.headline)
                Text("النسخ التلقائية تبقى على الجهاز. النسخ اليدوية الجديدة مشفرة بعبارة مرور. لا تحفظ معلومات الصحة الشخصية على iCloud.")
                Text("App lock", tableName: "FreePrivacy").font(.headline)
                Text("Your iPhone manages Face ID or your passcode. PhysiqueTrack only receives the authentication result.", tableName: "FreePrivacy")
                Text("privacy.processing", tableName: "Commercial")
                Text("privacy.purchases", tableName: "Commercial")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("سياسة الخصوصية")
    }
}
