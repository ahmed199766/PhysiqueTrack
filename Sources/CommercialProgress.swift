import SwiftUI
import Charts
import UIKit

/// Analytics use recorded observations only; missing days are not filled in or projected.
enum ProgressAnalyticsRange: String, CaseIterable, Identifiable {
    case week, month, quarter, halfYear, year, custom
    var id: Self { self }

    var title: String {
        switch self {
        case .week: return String(localized: "range.week", defaultValue: "Last 7 days", table: "CommercialProgress")
        case .month: return String(localized: "range.month", defaultValue: "Last 30 days", table: "CommercialProgress")
        case .quarter: return String(localized: "range.quarter", defaultValue: "Last 90 days", table: "CommercialProgress")
        case .halfYear: return String(localized: "range.half", defaultValue: "Last 6 months", table: "CommercialProgress")
        case .year: return String(localized: "range.year", defaultValue: "Last year", table: "CommercialProgress")
        case .custom: return String(localized: "range.custom", defaultValue: "Custom dates", table: "CommercialProgress")
        }
    }

    /// Half-open bounds include both user-selected calendar days and respect daylight saving.
    func bounds(now: Date, start: Date, end: Date, calendar: Calendar) -> Range<Date>? {
        let today = calendar.startOfDay(for: now)
        let upperDay = self == .custom ? calendar.startOfDay(for: end) : today
        let lower: Date?
        switch self {
        case .week: lower = calendar.date(byAdding: .day, value: -6, to: today)
        case .month: lower = calendar.date(byAdding: .day, value: -29, to: today)
        case .quarter: lower = calendar.date(byAdding: .day, value: -89, to: today)
        case .halfYear: lower = calendar.date(byAdding: .month, value: -6, to: today)
        case .year: lower = calendar.date(byAdding: .year, value: -1, to: today)
        case .custom: lower = calendar.startOfDay(for: start)
        }
        guard let lower, lower <= upperDay,
              let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) else { return nil }
        return lower..<upper
    }
}

struct ProgressAnalyticsBucket: Identifiable {
    let id: Date
    let average: Double
    let entries: Int
    let activeDays: Int
}

enum ProgressAnalytics {
    static func buckets(_ entries: [ProgressEntry], grouping: Calendar.Component, calendar: Calendar) -> [ProgressAnalyticsBucket] {
        let grouped = Dictionary(grouping: entries.filter { $0.weightKg.isFinite && $0.weightKg > 0 }) {
            calendar.dateInterval(of: grouping, for: $0.date)?.start ?? calendar.startOfDay(for: $0.date)
        }
        return grouped.map { date, records in
            ProgressAnalyticsBucket(id: date,
                                    average: records.reduce(0.0) { $0 + $1.weightKg } / Double(records.count),
                                    entries: records.count,
                                    activeDays: Set(records.map { calendar.startOfDay(for: $0.date) }).count)
        }.sorted { $0.id < $1.id }
    }
}

private struct ProgressMeasurementRecord: Identifiable {
    let id: UUID
    let date: Date
    let value: Double
}

struct AdvancedAnalyticsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    @AppStorage("bodyMeasurementUnit") private var measurementUnitRaw = BodyMeasurementUnit.cm.rawValue
    @State private var range: ProgressAnalyticsRange = .month
    @State private var grouping: Calendar.Component = .weekOfYear
    @State private var site: BodyMeasurementSite = .waist
    @State private var start = Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    @State private var end = Date()

    private var weights: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }
    private var measurements: BodyMeasurementUnit { BodyMeasurementUnit(rawValue: measurementUnitRaw) ?? .cm }

    var body: some View {
        Group {
            if pro.unlocked { contents }
        }
        .navigationTitle(Text("insights", tableName: "CommercialProgress"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Text("done", tableName: "CommercialProgress") }
            }
        }
        .onChange(of: pro.unlocked) { if !$0 { dismiss() } }
    }

    private var contents: some View {
        let bounds = range.bounds(now: Date(), start: start, end: end, calendar: calendar)
        let entries = store.sortedChronological.filter { bounds?.contains($0.date) == true }
        let buckets = ProgressAnalytics.buckets(entries, grouping: grouping, calendar: calendar)
        return List {
            Section {
                Picker(selection: $range) {
                    ForEach(ProgressAnalyticsRange.allCases) { value in Text(value.title).tag(value) }
                } label: { Text("dateRange", tableName: "CommercialProgress") }
                if range == .custom {
                    DatePicker(selection: $start, displayedComponents: .date) { Text("start", tableName: "CommercialProgress") }
                    DatePicker(selection: $end, displayedComponents: .date) { Text("end", tableName: "CommercialProgress") }
                }
                if bounds == nil {
                    Text("dateInvalid", tableName: "CommercialProgress").foregroundStyle(.secondary)
                } else if entries.isEmpty {
                    Text("noData", tableName: "CommercialProgress").foregroundStyle(.secondary)
                }
            }

            if !entries.isEmpty {
                Section {
                    LabeledContent {
                        Text(entries.count.formatted()).monospacedDigit()
                    } label: { Text("entries", tableName: "CommercialProgress") }
                    LabeledContent {
                        Text(Set(entries.map { calendar.startOfDay(for: $0.date) }).count.formatted()).monospacedDigit()
                    } label: { Text("activeDays", tableName: "CommercialProgress") }
                    if let first = entries.first, let last = entries.last, first.id != last.id {
                        LabeledContent {
                            Text(weights.formatted(last.weightKg - first.weightKg)).monospacedDigit()
                        } label: { Text("weightChange", tableName: "CommercialProgress") }
                    }
                } header: { Text("consistency", tableName: "CommercialProgress") }

                if !buckets.isEmpty {
                    Section {
                        Picker(selection: $grouping) {
                            Text("weekly", tableName: "CommercialProgress").tag(Calendar.Component.weekOfYear)
                            Text("monthly", tableName: "CommercialProgress").tag(Calendar.Component.month)
                        } label: { Text("summary", tableName: "CommercialProgress") }
                        Chart(buckets) { bucket in
                            LineMark(x: .value("Date", bucket.id), y: .value("Weight", weights.display(bucket.average)))
                            PointMark(x: .value("Date", bucket.id), y: .value("Weight", weights.display(bucket.average)))
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 180)
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityHidden(true)
                        ForEach(buckets.reversed()) { bucket in
                            LabeledContent {
                                Text(weights.formatted(bucket.average)).monospacedDigit()
                            } label: {
                                Text(bucket.id.formatted(grouping == .month ? Date.FormatStyle.dateTime.month(.wide).year() : Date.FormatStyle.dateTime.year().month().day()))
                                HStack {
                                    Text(bucket.entries.formatted() + " " + String(localized: "entries", defaultValue: "Entries", table: "CommercialProgress"))
                                    Text(bucket.activeDays.formatted() + " " + String(localized: "activeDays", defaultValue: "Days logged", table: "CommercialProgress"))
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text("averageWeight", tableName: "CommercialProgress") }
                }

                measurementSection(entries)
            }
        }
    }

    private func measurementSection(_ entries: [ProgressEntry]) -> some View {
        let records = entries.compactMap { entry -> ProgressMeasurementRecord? in
            guard let value = entry.measurement(site), value.isFinite && value > 0 else { return nil }
            return ProgressMeasurementRecord(id: entry.id, date: entry.date, value: value)
        }
        return Section {
            Picker(selection: $site) {
                ForEach(BodyMeasurementSite.allCases) { Text($0.title).tag($0) }
            } label: { Text("measurements", tableName: "CommercialProgress") }
            if records.isEmpty {
                Text("noData", tableName: "CommercialProgress").foregroundStyle(.secondary)
            } else {
                if let first = records.first, let last = records.last, records.count > 1 {
                    LabeledContent {
                        Text(measurements.formatted(last.value - first.value)).monospacedDigit()
                    } label: { Text("measurementChange", tableName: "CommercialProgress") }
                }
                ForEach(records.reversed()) { record in
                    LabeledContent {
                        Text(measurements.formatted(record.value)).monospacedDigit()
                    } label: { Text(record.date, format: .dateTime.year().month().day()) }
                }
            }
        } header: { Text("measurementHistory", tableName: "CommercialProgress") }
    }
}

private struct AdvancedCompareAlignment {
    var opacity = 0.5
    var zoom = 1.0
    var rotation = 0.0
    var horizontal = 0.0
    var vertical = 0.0
}

struct AdvancedCompareView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss

    let before: ProgressEntry
    let after: ProgressEntry
    let initialAngle: PhotoAngle

    @State private var angle: PhotoAngle?
    @State private var alignments: [PhotoAngle: AdvancedCompareAlignment] = [:]
    @State private var showsDashboard = false
    @State private var showsExport = false
    @State private var geometries: [PhotoAngle: ComparisonPhotoGeometry] = [:]
    @State private var images: [String: UIImage] = [:]

    private var currentAngle: PhotoAngle { angle ?? initialAngle }
    private var currentAlignment: AdvancedCompareAlignment {
        alignments[currentAngle] ?? AdvancedCompareAlignment()
    }
    private func setting<T>(_ keyPath: WritableKeyPath<AdvancedCompareAlignment, T>) -> Binding<T> {
        Binding {
            currentAlignment[keyPath: keyPath]
        } set: { value in
            var changed = currentAlignment
            changed[keyPath: keyPath] = value
            alignments[currentAngle] = changed
        }
    }

    var body: some View {
        Group {
            if pro.unlocked { editor }
        }
        .navigationTitle(Text("advancedCompare", tableName: "CommercialProgress"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Text("done", tableName: "CommercialProgress") }
            }
        }
        .onChange(of: pro.unlocked) { if !$0 { dismiss() } }
        .task {
            // Decode only this pair, using short-lived display-size copies.
            let filenames = PhotoAngle.allCases.flatMap { [before.filename(for: $0), after.filename(for: $0)] }.compactMap { $0 }
            for filename in Set(filenames) {
                guard !Task.isCancelled else { return }
                if let image = store.loadImage(filename: filename) {
                    images[filename] = image.normalizedUp(maxDimension: 900)
                }
                await Task.yield()
            }
            let angles = [initialAngle] + PhotoAngle.allCases.filter { $0 != initialAngle }
            for candidate in angles {
                guard !Task.isCancelled else { return }
                if let a = before.filename(for: candidate), let b = after.filename(for: candidate), a != b,
                   let first = store.loadImage(filename: a).flatMap(SidePhotoAlignment.Frame.init),
                   let last = store.loadImage(filename: b).flatMap(SidePhotoAlignment.Frame.init) {
                    let result = await ComparisonPhotoGeometry.analyze(before: first, after: last, side: candidate == .side)
                    guard !Task.isCancelled else { return }
                    geometries[candidate] = result
                }
            }
        }
        .sheet(isPresented: $showsExport) {
            NavigationStack {
                CommercialExportsView(initialFormat: .comparison, beforeID: before.id, afterID: after.id, initialAngle: currentAngle)
            }
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker(selection: Binding(get: { currentAngle }, set: { angle = $0 })) {
                    ForEach(PhotoAngle.allCases) { Text($0.arabicTitle).tag($0) }
                } label: { Text("angle", tableName: "CommercialProgress") }
                .pickerStyle(.menu)
                Toggle(isOn: $showsDashboard) { Text("dashboard", tableName: "CommercialProgress") }
                if showsDashboard {
                    ForEach(PhotoAngle.allCases) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.arabicTitle).font(.headline)
                            dashboardRow(item)
                        }
                    }
                } else {
                    overlayEditor
                }
                Button { showsExport = true } label: {
                    Label { Text("export", tableName: "CommercialProgress") } icon: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
    }

    @ViewBuilder private func dashboardRow(_ angle: PhotoAngle) -> some View {
        HStack(alignment: .top, spacing: 8) {
            dashboardPhoto(image(before, angle), before: true)
            dashboardPhoto(image(after, angle), before: false, geometry: geometries[angle] ?? ComparisonPhotoGeometry())
        }
    }

    @ViewBuilder private func dashboardPhoto(_ image: UIImage?, before: Bool, geometry: ComparisonPhotoGeometry = ComparisonPhotoGeometry()) -> some View {
        VStack(spacing: 5) {
            Text(before ? String(localized: "قبل") : String(localized: "بعد")).font(.caption).foregroundStyle(.secondary)
            if let image {
                ComparePhotoViewport(image: image, geometry: geometry).accessibilityHidden(true)
            } else {
                missingPhoto
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func image(_ entry: ProgressEntry, _ angle: PhotoAngle) -> UIImage? {
        entry.filename(for: angle).flatMap { images[$0] }
    }

    private var missingPhoto: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground))
            Text("missingPhoto", tableName: "CommercialProgress")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(6)
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
    }

    @ViewBuilder private var overlayEditor: some View {
        if let beforePhoto = image(before, currentAngle), let afterPhoto = image(after, currentAngle) {
            let alignment = currentAlignment
            Color.black
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        ZStack {
                            ComparePhotoLayer(image: beforePhoto, size: geo.size)
                            ComparePhotoLayer(image: afterPhoto, size: geo.size,
                                              geometry: geometries[currentAngle] ?? ComparisonPhotoGeometry())
                                .scaleEffect(alignment.zoom)
                                .rotationEffect(.degrees(alignment.rotation))
                                .offset(x: geo.size.width * alignment.horizontal, y: geo.size.height * alignment.vertical)
                                .opacity(alignment.opacity)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)

            slider("opacity", setting(\.opacity), 0...1, step: 0.05)
            slider("zoom", setting(\.zoom), 0.75...3, step: 0.05)
            slider("horizontal", setting(\.horizontal), -0.6...0.6, step: 0.025)
            slider("vertical", setting(\.vertical), -0.6...0.6, step: 0.025)
            slider("rotation", setting(\.rotation), -30...30, step: 1)
            Button { alignments[currentAngle] = AdvancedCompareAlignment() } label: {
                Text("reset", tableName: "CommercialProgress").frame(minHeight: 44)
            }
            Text("previewOnly", tableName: "CommercialProgress")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            missingPhoto
        }
    }

    private func slider(_ key: LocalizedStringKey, _ binding: Binding<Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key, tableName: "CommercialProgress").font(.subheadline)
            Slider(value: binding, in: range, step: step) { Text(key, tableName: "CommercialProgress") }
                .frame(minHeight: 44)
        }
    }
}
