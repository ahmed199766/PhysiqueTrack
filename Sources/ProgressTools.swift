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
    static var readableContentTypes: [UTType] { [.pdf, .jpeg, .json] }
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

struct ProgressReportView: View {
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    let entries: [ProgressEntry]
    @AppStorage("bodyMeasurementUnit") private var unitRaw = BodyMeasurementUnit.cm.rawValue
    private var unit: BodyMeasurementUnit { BodyMeasurementUnit(rawValue: unitRaw) ?? .cm }
    @State private var exporting = false
    @State private var document = ExportDataDocument()
    @State private var status = ""

    var body: some View {
        Form {
            Text("التقرير يتضمن التواريخ والوزن وقياسات الجسم دون الصور أو الملاحظات.")
            Text("احفظ الملف في مكان خاص لا على iCloud.")
                .foregroundStyle(.secondary)
            Button("تصدير PDF") {
                Task {
                    await pro.refreshEntitlement()
                    guard pro.unlocked, !entries.isEmpty else { return }
                    document = ExportDataDocument(data: makePDF())
                    exporting = true
                }
            }.disabled(!pro.unlocked || entries.isEmpty)
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("تقرير PDF")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("إغلاق") { dismiss() } } }
        .fileExporter(isPresented: $exporting, document: document, contentType: .pdf, defaultFilename: "PhysiqueTrack-Report") {
            if case .failure(let error) = $0 { status = error.localizedDescription }
            document = ExportDataDocument()
        }
    }

    private func makePDF() -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let render = UIGraphicsPDFRenderer(bounds: bounds)
        return render.pdfData { context in
            let sorted = entries.sorted { $0.date < $1.date }
            let date = DateFormatter()
            date.dateStyle = .medium
            let titleStyle: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: UIColor.black]
            let textStyle: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.black]
            for start in stride(from: 0, to: sorted.count, by: 4) {
                context.beginPage()
                (("PhysiqueTrack • " + String(localized: "تقرير PDF")) as NSString).draw(at: CGPoint(x: 36, y: 36), withAttributes: titleStyle)
                for (index, entry) in sorted[start..<min(start + 4, sorted.count)].enumerated() {
                    let top = CGFloat(90 + index * 180)
                    let heading = "\(date.string(from: entry.date))  •  \(weightUnit.formatted(entry.weightKg))"
                    (heading as NSString).draw(at: CGPoint(x: 36, y: top), withAttributes: textStyle)
                    let sites = BodyMeasurementSite.allCases.filter { entry.measurement($0) != nil }
                    for (i, site) in sites.enumerated() {
                        if let cm = entry.measurement(site) {
                            let row = "\(site.title): \(unit.formatted(cm))"
                            (row as NSString).draw(in: CGRect(x: 36 + CGFloat(i % 2) * 260, y: top + 25 + CGFloat(i / 2) * 22, width: 250, height: 22), withAttributes: textStyle)
                        }
                    }
                }
            }
        }
    }
}

struct ComparisonExportView: View {
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    let before: UIImage
    let after: UIImage
    var afterMirrored = false
    @State private var exporting = false
    @State private var document = ExportDataDocument()
    @State private var status = ""

    var body: some View {
        Form {
            HStack(spacing: 8) {
                ComparePhotoViewport(image: before)
                ComparePhotoViewport(image: after, mirrored: afterMirrored)
            }
            Text("الصورة تتضمن صور جسمك دون طمس تلقائي. راجعها قبل حفظها أو مشاركتها.")
            Button("حفظ صورة المقارنة") {
                Task {
                    await pro.refreshEntitlement()
                    guard pro.unlocked else { return }
                    let image = renderComparison()
                    guard let bytes = image.jpegData(compressionQuality: 0.9) else { return }
                    document = ExportDataDocument(data: bytes)
                    exporting = true
                }
            }.disabled(!pro.unlocked)
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("تصدير صورة المقارنة")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("إغلاق") { dismiss() } } }
        .fileExporter(isPresented: $exporting, document: document, contentType: .jpeg, defaultFilename: "PhysiqueTrack-Comparison") {
            if case .failure(let error) = $0 { status = error.localizedDescription }
            document = ExportDataDocument()
        }
    }

    private func renderComparison() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 900), format: format).image { context in
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 1200, height: 900))
            for (index, image) in [before, after].enumerated() {
                guard image.size.width > 0, image.size.height > 0 else { continue }
                let rect = CGRect(x: CGFloat(index) * 600, y: 0, width: 600, height: 800)
                let scale = max(rect.width / image.size.width, rect.height / image.size.height)
                let width = image.size.width * scale, height = image.size.height * scale
                let context = context.cgContext
                context.saveGState()
                context.clip(to: rect)
                if index == 1 && afterMirrored {
                    context.translateBy(x: 2 * rect.midX, y: 0)
                    context.scaleBy(x: -1, y: 1)
                }
                image.draw(in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2,
                                      width: width, height: height))
                context.restoreGState()
                let title = index == 0 ? String(localized: "قبل") : String(localized: "بعد")
                (title as NSString).draw(at: CGPoint(x: CGFloat(index) * 600 + 24, y: 830),
                                        withAttributes: [.font: UIFont.boldSystemFont(ofSize: 30), .foregroundColor: UIColor.white])
            }
        }
    }
}
