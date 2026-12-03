import SwiftUI

struct BodyMeasurementSummary: View {
    let entry: ProgressEntry
    var before: ProgressEntry? = nil
    @AppStorage("bodyMeasurementUnit") private var unitRaw = BodyMeasurementUnit.cm.rawValue
    private var unit: BodyMeasurementUnit { BodyMeasurementUnit(rawValue: unitRaw) ?? .cm }
    private var sites: [BodyMeasurementSite] {
        BodyMeasurementSite.allCases.filter { entry.measurement($0) != nil && (before == nil || before?.measurement($0) != nil) }
    }
    var body: some View {
        if !sites.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label(before == nil ? String(localized: "قياسات الجسم") : String(localized: "فرق قياسات الجسم"), systemImage: "ruler").font(.headline)
                ForEach(sites) { site in
                    if let cm = entry.measurement(site) {
                        HStack {
                            Text(site.title)
                            Spacer()
                            if let old = before?.measurement(site) {
                                Text(unit.formatted(old) + " → " + unit.formatted(cm)).font(.caption).foregroundStyle(.secondary)
                                Text((cm > old ? "+" : "") + unit.formatted(cm - old)).bold()
                            } else { Text(unit.formatted(cm)).monospacedDigit() }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
