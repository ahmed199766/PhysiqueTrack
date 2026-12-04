import SwiftUI

enum CompareMode: String, CaseIterable, Identifiable {
    case sideBySide
    case slider

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sideBySide: return String(localized: "جنباً إلى جنب")
        case .slider: return String(localized: "شريط السحب")
        }
    }
}

struct CompareView: View {
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @State private var showPro = false
    @State private var showImageExport = false

    @State private var selectedAngle: PhotoAngle = .front
    @State private var compareMode: CompareMode = .sideBySide
    @State private var beforeEntryId: UUID?
    @State private var afterEntryId: UUID?
    @State private var sliderPosition: CGFloat = 0.5
    @State private var showTimelapse = false
    @State private var mirrorAfter = false

    private var entriesWithAngle: [ProgressEntry] {
        store.sortedChronological.filter { $0.filename(for: selectedAngle) != nil }
    }

    private var beforeEntry: ProgressEntry? {
        entriesWithAngle.first { $0.id == beforeEntryId } ?? entriesWithAngle.first
    }

    private var afterEntry: ProgressEntry? {
        entriesWithAngle.first { $0.id == afterEntryId } ?? entriesWithAngle.last
    }

    private static let shortDate: DateFormatter = {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateStyle = .short
        return df
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("الزاوية", selection: $selectedAngle) {
                        ForEach(PhotoAngle.allCases) { angle in
                            Text(angle.arabicTitle).tag(angle)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedAngle) { _ in
                        mirrorAfter = false
                        syncDefaultSelection()
                    }

                    if entriesWithAngle.count < 2 {
                        VStack(spacing: 12) {
                            Image(systemName: "rectangle.split.2x1")
                                .font(.system(size: 46))
                                .foregroundColor(.secondary)
                            Text("أضف صورتين على الأقل لزاوية (\(selectedAngle.arabicTitle)) للمقارنة")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.vertical, 60)
                    } else {
                        Picker("طريقة العرض", selection: $compareMode) {
                            ForEach(CompareMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        selectionPickers

                        if let before = beforeEntry, let after = afterEntry {
                            deltaSummaryBar(before: before, after: after)
                            BodyMeasurementSummary(entry: after, before: before)

                            if let beforeImg = store.loadImage(filename: before.filename(for: selectedAngle)),
                               let afterImg = store.loadImage(filename: after.filename(for: selectedAngle)) {
                                if selectedAngle == .side && before.id != after.id {
                                    Toggle("عكس صورة بعد", isOn: $mirrorAfter)
                                }

                                Button {
                                    if pro.unlocked { showImageExport = true } else { showPro = true }
                                } label: {
                                    Label("تصدير صورة المقارنة", systemImage: "square.and.arrow.up")
                                }
                                .buttonStyle(.bordered)
                                .disabled(before.id == after.id)
                                if compareMode == .sideBySide {
                                    sideBySideView(before: before, beforeImg: beforeImg, after: after, afterImg: afterImg)
                                } else {
                                    sliderCompareView(beforeImg: beforeImg, afterImg: afterImg)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("المقارنة")
            .onAppear(perform: syncDefaultSelection)
            .onChange(of: beforeEntry?.id) { _ in mirrorAfter = false }
            .onChange(of: afterEntry?.id) { _ in mirrorAfter = false }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showTimelapse = true
                    } label: {
                        Label("فيديو التطور", systemImage: "film")
                    }
                }
            }
            .sheet(isPresented: $showPro) { NavigationStack { ProPaywall() } }
            .sheet(isPresented: $showImageExport) {
                if let before = beforeEntry, let after = afterEntry,
                   let first = store.loadImage(filename: before.filename(for: selectedAngle)),
                   let last = store.loadImage(filename: after.filename(for: selectedAngle)) {
                    NavigationStack { ComparisonExportView(before: first, after: last, afterMirrored: mirrorAfter) }
                }
            }
            .onChange(of: pro.unlocked) { if !$0 { showImageExport = false } }
            .sheet(isPresented: $showTimelapse) {
                NavigationStack { TimelapseView(angle: selectedAngle) }
            }
        }
    }

    private func syncDefaultSelection() {
        let list = entriesWithAngle
        guard list.count >= 2 else {
            beforeEntryId = nil
            afterEntryId = nil
            return
        }
        if beforeEntryId == nil || !list.contains(where: { $0.id == beforeEntryId }) {
            beforeEntryId = list.first?.id
        }
        if afterEntryId == nil || !list.contains(where: { $0.id == afterEntryId }) {
            afterEntryId = list.last?.id
        }
    }

    private var selectionPickers: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("قبل")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Picker("قبل", selection: Binding(
                    get: { beforeEntry?.id ?? UUID() },
                    set: { beforeEntryId = $0 }
                )) {
                    ForEach(entriesWithAngle) { entry in
                        Text("\(Self.shortDate.string(from: entry.date)) (\(weightUnit.formatted(entry.weightKg)))")
                            .tag(entry.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("بعد")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Picker("بعد", selection: Binding(
                    get: { afterEntry?.id ?? UUID() },
                    set: { afterEntryId = $0 }
                )) {
                    ForEach(entriesWithAngle) { entry in
                        Text("\(Self.shortDate.string(from: entry.date)) (\(weightUnit.formatted(entry.weightKg)))")
                            .tag(entry.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func deltaSummaryBar(before: ProgressEntry, after: ProgressEntry) -> some View {
        let weightDiff = after.weightKg - before.weightKg
        let days = Calendar.current.dateComponents([.day], from: before.date, to: after.date).day ?? 0
        let sign = weightDiff > 0 ? "+" : ""

        return HStack {
            VStack(spacing: 2) {
                Text("فارق الوزن")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text(sign + weightUnit.formatted(weightDiff))
                    .font(.headline.monospacedDigit())
                    .foregroundColor(weightDiff <= 0 ? .green : .orange)
            }
            .frame(maxWidth: .infinity)

            Divider().frame(height: 28)

            VStack(spacing: 2) {
                Text("المدة الزمنية")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text("\(abs(days)) يوم")
                    .font(.headline.monospacedDigit())
            }
            .frame(maxWidth: .infinity)

        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func sideBySideView(
        before: ProgressEntry,
        beforeImg: UIImage,
        after: ProgressEntry,
        afterImg: UIImage
    ) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                ComparePhotoViewport(image: beforeImg)
                ComparePhotoViewport(image: afterImg, mirrored: mirrorAfter)
            }
            HStack(spacing: 8) {
                Text(String(localized: "قبل") + " • " + weightUnit.formatted(before.weightKg))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                Text(String(localized: "بعد") + " • " + weightUnit.formatted(after.weightKg))
                    .foregroundColor(.accentColor)
                    .frame(maxWidth: .infinity)
            }
            .font(.caption.bold())
            .multilineTextAlignment(.center)
        }
    }

    private func sliderCompareView(beforeImg: UIImage, afterImg: UIImage) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let splitX = max(16, min(w - 16, w * sliderPosition))

            ZStack(alignment: .leading) {
                Image(uiImage: afterImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: w, height: h)
                    .scaleEffect(x: mirrorAfter ? -1 : 1, y: 1)
                    .clipped()

                Image(uiImage: beforeImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: w, height: h)
                    .clipped()
                    .mask(
                        HStack(spacing: 0) {
                            Rectangle().frame(width: splitX)
                            Spacer(minLength: 0)
                        }
                    )

                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2.5, height: h)
                    .offset(x: splitX - 1.25)

                Circle()
                    .fill(Color.white)
                    .frame(width: 36, height: 36)
                    .shadow(radius: 4)
                    .overlay {
                        Image(systemName: "arrow.left.and.right")
                            .font(.caption.bold())
                            .foregroundColor(.black)
                    }
                    .offset(x: splitX - 18)

                VStack {
                    HStack {
                        Text("قبل")
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: Capsule())
                        Spacer()
                        Text("بعد")
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.85), in: Capsule())
                    }
                    .padding(12)
                    Spacer()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        sliderPosition = max(0.05, min(0.95, value.location.x / w))
                    }
            )
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 440)
    }
}


struct ComparePhotoViewport: View {
    let image: UIImage
    var mirrored = false

    var body: some View {
        Color.black
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                        .clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
