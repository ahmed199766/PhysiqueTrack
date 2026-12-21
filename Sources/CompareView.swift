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
    @State private var showsAdvanced = false
    @State private var showsPro = false

    @State private var selectedAngle: PhotoAngle = .front
    @State private var compareMode: CompareMode = .sideBySide
    @State private var beforeEntryId: UUID?
    @State private var afterEntryId: UUID?
    @State private var sliderPosition: CGFloat = 0.5
    @State private var completedPair: PhotoPair?
    @State private var automaticGeometry = ComparisonPhotoGeometry()
    @State private var framingByPair: [PhotoPair: ComparisonFramingAdjustment] = [:]
    @State private var showsFraming = false

    private struct PhotoPair: Hashable {
        let before: String
        let after: String
        let angle: PhotoAngle
    }

    private var photoPair: PhotoPair? {
        guard let before = beforeEntry?.filename(for: selectedAngle),
              let after = afterEntry?.filename(for: selectedAngle), before != after else { return nil }
        return PhotoPair(before: before, after: after, angle: selectedAngle)
    }

    private var displayGeometry: ComparisonPhotoGeometry {
        guard let pair = photoPair else { return ComparisonPhotoGeometry() }
        let automatic = completedPair == pair ? automaticGeometry : ComparisonPhotoGeometry()
        return framingByPair[pair]?.applying(to: automatic) ?? automatic
    }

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
                            if before.id != after.id {
                                Button {
                                    if pro.unlocked { showsAdvanced = true } else { showsPro = true }
                                } label: {
                                    Label { Text("advancedCompare", tableName: "CommercialProgress") } icon: {
                                        Image(systemName: pro.unlocked ? "slider.horizontal.3" : "lock")
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                            }

                            if let beforeImg = store.loadImage(filename: before.filename(for: selectedAngle)),
                               let afterImg = store.loadImage(filename: after.filename(for: selectedAngle)) {
                                if let pair = photoPair { framingControls(pair) }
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
            .sheet(isPresented: $showsAdvanced) {
                if let before = beforeEntry, let after = afterEntry {
                    NavigationStack {
                        AdvancedCompareView(before: before, after: after, initialAngle: selectedAngle)
                    }
                }
            }
            .sheet(isPresented: $showsPro) { NavigationStack { ProPaywall() } }
            .onAppear(perform: syncDefaultSelection)
            .onChange(of: photoPair) { _ in showsFraming = false }
            .task(id: photoPair) { [pair = photoPair] in
                guard let pair, completedPair != pair,
                      let before = store.loadImage(filename: pair.before).flatMap(SidePhotoAlignment.Frame.init),
                      let after = store.loadImage(filename: pair.after).flatMap(SidePhotoAlignment.Frame.init) else { return }
                let geometry = await ComparisonPhotoGeometry.analyze(before: before, after: after, side: pair.angle == .side)
                guard !Task.isCancelled else { return }
                automaticGeometry = geometry
                completedPair = pair
            }

        }
    }

    private func framingControls(_ pair: PhotoPair) -> some View {
        let adjustment = Binding<ComparisonFramingAdjustment> {
            framingByPair[pair] ?? ComparisonFramingAdjustment()
        } set: { framingByPair[pair] = $0 }
        return DisclosureGroup(isExpanded: $showsFraming) {
            VStack(alignment: .leading, spacing: 8) {
                Text("frameHint", tableName: "CameraAndFrame").font(.caption).foregroundStyle(.secondary)
                framingSlider("frameSize", value: adjustment.zoom, range: 0.5...2)
                framingSlider("frameHorizontal", value: adjustment.x, range: -0.45...0.45)
                framingSlider("frameVertical", value: adjustment.y, range: -0.45...0.45)
                Button { framingByPair.removeValue(forKey: pair) } label: {
                    Text("frameReset", tableName: "CameraAndFrame").frame(minHeight: 44)
                }
            }
        } label: {
            Label {
                Text("frameAdjust", tableName: "CameraAndFrame")
            } icon: { Image(systemName: "viewfinder") }
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func framingSlider(_ key: LocalizedStringKey, value: Binding<Double>,
                               range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key, tableName: "CameraAndFrame").font(.caption)
            Slider(value: value, in: range, step: 0.01) { Text(key, tableName: "CameraAndFrame") }
                .frame(minHeight: 44)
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
                    .foregroundStyle(.primary)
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
                ComparePhotoViewport(image: afterImg, geometry: displayGeometry)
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
        Color.black
            .aspectRatio(ComparisonPhotoGeometry.viewportAspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let splitX = max(16, min(w - 16, w * sliderPosition))

                    ZStack(alignment: .leading) {
                        ComparePhotoLayer(image: afterImg, size: geo.size, geometry: displayGeometry)

                        ComparePhotoLayer(image: beforeImg, size: geo.size)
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
                                guard w > 0 else { return }
                                sliderPosition = max(0.05, min(0.95, value.location.x / w))
                            }
                    )
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("basicSlider", tableName: "CommercialProgress"))
        .accessibilityValue(Text(Double(sliderPosition).formatted(.percent.precision(.fractionLength(0)))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: sliderPosition = min(0.95, sliderPosition + 0.05)
            case .decrement: sliderPosition = max(0.05, sliderPosition - 0.05)
            @unknown default: break
            }
        }
    }
}


struct ComparePhotoViewport: View {
    let image: UIImage
    var geometry = ComparisonPhotoGeometry()

    var body: some View {
        Color.black
            .aspectRatio(ComparisonPhotoGeometry.viewportAspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ComparePhotoLayer(image: image, size: geo.size, geometry: geometry)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct ComparePhotoLayer: View {
    let image: UIImage
    let size: CGSize
    var geometry = ComparisonPhotoGeometry()

    var body: some View {
        Color.black
            .frame(width: size.width, height: size.height)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(x: geometry.mirrored ? -geometry.scale : geometry.scale, y: geometry.scale)
                    .offset(x: geometry.x * size.width, y: geometry.y * size.height)
            }
            .clipped()
    }
}
