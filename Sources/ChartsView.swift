import SwiftUI
import Charts

struct ChartsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @State private var showsInsights = false
    @State private var showsPro = false
    @Environment(\.colorScheme) private var colorScheme

    private var weightColor: Color { colorScheme == .dark ? .accentColor : Color(red: 0.02, green: 0.40, blue: 0.29) }
    private var measurementColor: Color { colorScheme == .dark ? .cyan : Color(red: 0.02, green: 0.34, blue: 0.52) }

    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @AppStorage("bodyMeasurementUnit") private var unitRaw = BodyMeasurementUnit.cm.rawValue
    private var unit: BodyMeasurementUnit { BodyMeasurementUnit(rawValue: unitRaw) ?? .cm }
    @State private var selectedSite: BodyMeasurementSite = .waist

    private var chronological: [ProgressEntry] { store.sortedChronological }

    private var measurementEntries: [ProgressEntry] {
        chronological.filter { $0.measurement(selectedSite) != nil }
    }

    private var weightBounds: ClosedRange<Double> {
        let weights = chronological.map { weightUnit.display($0.weightKg) }
        let pad = weightUnit.display(2)
        let minW = (weights.min() ?? weightUnit.display(70)) - pad
        let maxW = (weights.max() ?? weightUnit.display(80)) + pad
        return max(0, minW)...maxW
    }

    private var measurementBounds: ClosedRange<Double> {
        let values = measurementEntries.compactMap { $0.measurement(selectedSite).map { unit.display($0) } }
        let pad = unit == .inch ? 0.5 : 1.5
        return max(0, (values.min() ?? 0) - pad)...((values.max() ?? 10) + pad)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Button {
                        if pro.unlocked { showsInsights = true } else { showsPro = true }
                    } label: {
                        Label { Text("insights", tableName: "CommercialProgress") } icon: {
                            Image(systemName: pro.unlocked ? "chart.bar.xaxis" : "lock")
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    if chronological.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 48))
                                .foregroundColor(.secondary)
                            Text("لا توجد بيانات كافية للرسم البياني بعد")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 70)
                    } else {
                        weightChartCard
                        statsGrid
                        measurementChartCard
                    }
                }
                .padding()
            }
            .navigationTitle("الرسم البياني")
            .sheet(isPresented: $showsInsights) { NavigationStack { AdvancedAnalyticsView() } }
            .sheet(isPresented: $showsPro) { NavigationStack { ProPaywall() } }

        }
    }

    private var weightChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "تغيّر الوزن") + " (\(weightUnit.rawValue))")
                .font(.headline)

            Chart(chronological) { entry in
                AreaMark(
                    x: .value("التاريخ", entry.date),
                    yStart: .value("بداية", weightBounds.lowerBound),
                    yEnd: .value("الوزن", weightUnit.display(entry.weightKg))
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [weightColor.opacity(0.35), weightColor.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("التاريخ", entry.date),
                    y: .value("الوزن", weightUnit.display(entry.weightKg))
                )
                .foregroundStyle(weightColor)
                .lineStyle(StrokeStyle(lineWidth: 3))
                .interpolationMethod(.catmullRom)

                PointMark(
                    x: .value("التاريخ", entry.date),
                    y: .value("الوزن", weightUnit.display(entry.weightKg))
                )
                .foregroundStyle(Color.primary)
                .symbolSize(80)
            }
            .chartYScale(domain: weightBounds)
            .frame(height: 230)
            .environment(\.layoutDirection, .leftToRight)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var measurementChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("تطور قياسات الجسم").font(.headline)
            Picker("القياس", selection: $selectedSite) {
                ForEach(BodyMeasurementSite.allCases) { site in Text(site.title).tag(site) }
            }.pickerStyle(.menu)
            Text(unit.title).font(.caption).foregroundStyle(.secondary)
            if measurementEntries.isEmpty {
                Text("لا توجد قياسات مسجلة لهذا الجزء بعد.").foregroundStyle(.secondary)
            } else {
                Chart(measurementEntries) { entry in
                    if let cm = entry.measurement(selectedSite) {
                        LineMark(x: .value("التاريخ", entry.date), y: .value(selectedSite.title, unit.display(cm)))
                            .foregroundStyle(measurementColor).lineStyle(StrokeStyle(lineWidth: 3))
                        PointMark(x: .value("التاريخ", entry.date), y: .value(selectedSite.title, unit.display(cm)))
                            .foregroundStyle(Color.primary).symbolSize(80)
                    }
                }
                .chartYScale(domain: measurementBounds)
                .frame(height: 200)
                .environment(\.layoutDirection, .leftToRight)
                if let first = measurementEntries.first?.measurement(selectedSite),
                   let last = measurementEntries.last?.measurement(selectedSite), measurementEntries.count > 1 {
                    Text(String(localized: "التغير") + ": " + (last > first ? "+" : "") + unit.formatted(last - first))
                        .font(.subheadline.monospacedDigit())
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var statsGrid: some View {
        let weights = chronological.map { $0.weightKg }
        let minW = weights.min() ?? 0
        let maxW = weights.max() ?? 0
        let avgW = weights.reduce(0, +) / Double(max(1, weights.count))

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            miniStat(title: String(localized: "أقل وزن"), value: weightUnit.formatted(minW), color: .green)
            miniStat(title: String(localized: "أعلى وزن"), value: weightUnit.formatted(maxW), color: .orange)
            miniStat(title: String(localized: "المتوسط"), value: weightUnit.formatted(avgW), color: .accentColor)
            miniStat(title: String(localized: "عدد التسجيلات"), value: "\(chronological.count)", color: .cyan)
        }
    }

    private func miniStat(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}
