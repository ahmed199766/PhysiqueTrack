import SwiftUI
import UIKit
import UserNotifications
import UniformTypeIdentifiers

struct WeightGoalCard: View {
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @EnvironmentObject private var store: DataStore
    @AppStorage("weightGoalKg") private var goal = 0.0
    @State private var edit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("الوزن المستهدف", systemImage: "target").font(.headline)
                Spacer()
                Button("تعديل") { edit = true }
            }
            if goal > 0 {
                Text(weightUnit.formatted(goal)).font(.title2.bold())
                if let current = store.latestEntry?.weightKg {
                    Text(String(localized: "المتبقي") + ": " + weightUnit.formatted(abs(current - goal)))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("حدد هدفك الشخصي إذا رغبت.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $edit) {
            NavigationStack { WeightGoalEditor() }
        }
    }
}

struct WeightGoalEditor: View {
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @AppStorage("weightGoalKg") private var goal = 0.0
    @State private var raw = ""
    @Environment(\.dismiss) private var dismiss

    private var value: Double? {
        guard let v = NumberParser.parseDouble(raw), v.isFinite, weightUnit.canonical(v) > 0, weightUnit.canonical(v) <= 500 else { return nil }
        let kg = weightUnit.canonical(v)
        return goal > 0 && abs(goal - kg) < 0.0001 ? goal : kg
    }

    var body: some View {
        Form {
            HStack {
                TextField("الوزن المستهدف", text: $raw).keyboardType(.decimalPad)
                Text(weightUnit.rawValue).foregroundStyle(.secondary)
            }
            Button("حفظ") {
                if let value { goal = value; dismiss() }
            }.disabled(value == nil)
            Button("إزالة الهدف", role: .destructive) { goal = 0; dismiss() }
        }
        .navigationTitle("الوزن المستهدف")
        .onAppear { if goal > 0 { raw = weightUnit.input(goal) } }
    }
}

struct ReminderSettingsView: View {
    @State private var weekday = 1
    @State private var time = Date()
    @State private var message = ""
    @State private var enabled = false
    private let identifier = "physiquetrack.weekly.photo"

    var body: some View {
        Form {
            Picker("اليوم", selection: $weekday) {
                ForEach(1...7, id: \.self) { day in
                    Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                }
            }
            DatePicker("الوقت", selection: $time, displayedComponents: .hourAndMinute)
            Button("تفعيل التذكير") { Task { await schedule() } }
            if enabled {
                Button("إيقاف التذكير", role: .destructive) {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
                    enabled = false
                    message = ""
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            Text("التذكير محلي ولا يتضمن صوراً أو قياسات.").font(.footnote)
        }
        .navigationTitle("تذكير أسبوعي")
        .task {
            let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
            if let request = requests.first(where: { $0.identifier == identifier }),
               let trigger = request.trigger as? UNCalendarNotificationTrigger {
                enabled = true
                weekday = trigger.dateComponents.weekday ?? 1
                time = Calendar.current.date(bySettingHour: trigger.dateComponents.hour ?? 9,
                                             minute: trigger.dateComponents.minute ?? 0, second: 0, of: Date()) ?? Date()
            }
        }
    }

    @MainActor private func schedule() async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                message = String(localized: "اسمح بالإشعارات من إعدادات الآيفون.")
                return
            }
            var components = Calendar.current.dateComponents([.hour, .minute], from: time)
            components.weekday = weekday
            let content = UNMutableNotificationContent()
            content.title = "PhysiqueTrack"
            content.body = String(localized: "حان وقت التوثيق إذا كنت ترغب.")
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            enabled = true
            message = String(localized: "تم تفعيل التذكير.")
        } catch { message = error.localizedDescription }
    }
}

struct ExportDataDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data = Data()
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
