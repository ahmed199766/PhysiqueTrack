import SwiftUI
import UniformTypeIdentifiers
import LocalAuthentication
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: DataStore
    @State private var showingPro = false
    @AppStorage("appLockEnabled") private var appLockEnabled: Bool = false
    @AppStorage("appTheme") private var appThemeRaw: String = AppThemeOption.dark.rawValue
    @AppStorage("bodyMeasurementUnit") private var measurementUnit = BodyMeasurementUnit.cm.rawValue
    @AppStorage("weightUnit") private var weightUnit = WeightUnit.kg.rawValue

    @State private var alertMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("PhysiqueTrack Pro") {
                    Button { showingPro = true } label: {
                        Label { Text("settings.pro", tableName: "Commercial") } icon: { Image(systemName: "sparkles") }
                    }
                    NavigationLink {
                        CommercialExportsView()
                    } label: {
                        Label { Text("settings.exports", tableName: "Commercial") } icon: { Image(systemName: "square.and.arrow.up") }
                    }
                }

                Section("الخصوصية والأمان") {
                    Toggle(isOn: Binding(get: { appLockEnabled }, set: { enabled in
                        if enabled && !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
                            alertMessage = String(localized: "فعّل رمز دخول الآيفون حتى تستخدم قفل التطبيق.")
                        } else {
                            appLockEnabled = enabled
                        }
                    })) {
                        Label("قفل التطبيق بـ Face ID أو الرمز", systemImage: "faceid")
                    }
                    NavigationLink("سياسة الخصوصية") { PrivacyNotice() }
                }

                Section("أهداف وتذكيرات") {
                    NavigationLink("الوزن المستهدف") { WeightGoalEditor() }
                    NavigationLink("تذكير أسبوعي") { ReminderSettingsView() }
                }

                Section("اللغة") {
                    Button("تغيير لغة التطبيق من إعدادات الآيفون") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

                Section("وحدات القياس") {
                    Picker("وحدة الوزن", selection: $weightUnit) {
                        ForEach(WeightUnit.allCases) { unit in Text(unit.title).tag(unit.rawValue) }
                    }
                    Picker("وحدة قياسات الجسم", selection: $measurementUnit) {
                        ForEach(BodyMeasurementUnit.allCases) { unit in Text(unit.title).tag(unit.rawValue) }
                    }
                }

                Section("المظهر") {
                    Picker("السمة", selection: $appThemeRaw) {
                        ForEach(AppThemeOption.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("النسخ الاحتياطي") {
                    NavigationLink { SecureBackupView() } label: {
                        Label("النسخ الاحتياطي المشفر", systemImage: "lock.shield")
                    }
                }

                Section("معلومات التخزين المحلي") {
                    HStack {
                        Text("عدد التسجيلات")
                        Spacer()
                        Text("\(store.entries.count)")
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("عدد الصور المحفوظة")
                        Spacer()
                        Text("\(store.totalPhotoCount)")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("الإعدادات")
            .sheet(isPresented: $showingPro) { NavigationStack { ProPaywall() } }
            .alert("PhysiqueTrack", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("حسناً", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

}
