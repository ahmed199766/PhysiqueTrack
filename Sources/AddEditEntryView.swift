import SwiftUI
import PhotosUI

struct AddEditEntryView: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss

    let editingEntry: ProgressEntry?

    @State private var date: Date = Date()
    @State private var weightText: String = ""
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    @AppStorage("bodyMeasurementUnit") private var unitRaw = BodyMeasurementUnit.cm.rawValue
    @State private var measurementText: [String: String] = [:]
    @State private var measurementsExpanded = false
    @ScaledMetric(relativeTo: .caption) private var photoButtonHeight: CGFloat = 44
    @State private var didLoad = false
    private var unit: BodyMeasurementUnit { BodyMeasurementUnit(rawValue: unitRaw) ?? .cm }
    @State private var notes: String = ""

    /// Stores newly chosen images or loaded existing images
    @State private var images: [PhotoAngle: UIImage] = [:]
    /// Tracks which angles were modified when editing
    @State private var modifiedAngles: Set<PhotoAngle> = []

    @State private var activeCameraAngle: PhotoAngle?
    @State private var pickerItems: [PhotoAngle: PhotosPickerItem?] = [:]
    @State private var errorMessage: String?

    init(editingEntry: ProgressEntry? = nil) {
        self.editingEntry = editingEntry
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("التاريخ", selection: $date, displayedComponents: .date)
                    numberRow(String(localized: "الوزن"), unit: weightUnit.rawValue, value: $weightText)
                }

                Section {
                    ForEach(PhotoAngle.allCases) { angle in
                        photoSlotRow(for: angle)
                    }
                } header: {
                    Text("صور التطور (تُحفظ داخل التطبيق فقط)")
                }

                Section {
                    DisclosureGroup("قياسات الجسم (اختيارية)", isExpanded: $measurementsExpanded) {
                        ForEach(BodyMeasurementSite.allCases) { site in
                            numberRow(site.title, unit: unit.rawValue, value: Binding(
                                get: { measurementText[site.rawValue] ?? "" },
                                set: { measurementText[site.rawValue] = $0 }
                            ))
                        }
                        Text("قِس بنفس المكان والظروف كل مرة. اترك القياسات غير المعروفة فارغة.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("ملاحظات") {
                    TextField("مثال: صباحاً قبل الإفطار، إضاءة طبيعية...", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }

            }
            .alert(Text(errorMessage ?? ""), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("إغلاق", role: .cancel) { errorMessage = nil }
            }
            .navigationTitle(editingEntry == nil ? String(localized: "تسجيل جديد") : String(localized: "تعديل التسجيل"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .bold()
                }
            }
            .onAppear(perform: loadInitialData)
            .fullScreenCover(item: $activeCameraAngle) { angle in
                GhostCameraView(
                    angle: angle,
                    ghostImage: store.latestPhoto(for: angle, excluding: editingEntry?.id)
                ) { captured in
                    images[angle] = captured
                    modifiedAngles.insert(angle)
                }
            }
        }
    }

    private func numberRow(_ label: String, unit: String, value: Binding<String>) -> some View {
        let name = label + " (\(unit))"
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(name).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 12)
                numberField(name, unit: unit, value: value).frame(width: 100)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(name)
                numberField(name, unit: unit, value: value)
            }
        }
    }

    private func numberField(_ label: String, unit: String, value: Binding<String>) -> some View {
        TextField(unit, text: value)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .accessibilityLabel(Text(label))
    }

    @ViewBuilder
    private func photoSlotRow(for angle: PhotoAngle) -> some View {
        let currentImg = images[angle]
        let pickerBinding = Binding<PhotosPickerItem?>(
            get: { pickerItems[angle] ?? nil },
            set: { newItem in
                pickerItems[angle] = newItem
                if let item = newItem {
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let uiImg = UIImage(data: data) {
                            await MainActor.run {
                                images[angle] = uiImg.normalizedUp(maxDimension: 1600)
                                modifiedAngles.insert(angle)
                            }
                        }
                    }
                }
            }
        )

        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.secondary.opacity(0.15))
                    .frame(width: 64, height: 84)

                if let img = currentImg {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    Image(systemName: angle.systemImage)
                        .font(.title2)
                        .foregroundColor(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(angle.arabicTitle)
                    .font(.headline)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        photoActions(for: angle, selection: pickerBinding, hasImage: currentImg != nil)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading, spacing: 4) {
                        photoActions(for: angle, selection: pickerBinding, hasImage: currentImg != nil)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func photoActions(for angle: PhotoAngle, selection: Binding<PhotosPickerItem?>, hasImage: Bool) -> some View {
        Button {
            activeCameraAngle = angle
        } label: {
            photoActionLabel("كاميرا", icon: "camera.fill", background: Color.accentColor.opacity(0.18))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("كاميرا التطابق تعرض آخر صورة التقطتها بنفس الزاوية بشفافية لمساعدتك على الوقوف بنفس المسافة."))

        PhotosPicker(selection: selection, matching: .images) {
            photoActionLabel("استيراد", icon: "photo", background: Color.secondary.opacity(0.18))
        }
        .buttonStyle(.plain)

        if hasImage {
            Button(role: .destructive) {
                images.removeValue(forKey: angle)
                modifiedAngles.insert(angle)
            } label: {
                Label("حذف", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .foregroundColor(.red)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private func photoActionLabel(_ title: LocalizedStringKey, icon: String, background: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.bold())
        .fixedSize(horizontal: true, vertical: true)
        .padding(.horizontal, 10)
        .frame(height: photoButtonHeight)
        .background(background, in: Capsule())
        .contentShape(Capsule())
    }

    private func loadInitialData() {
        guard !didLoad else { return }
        didLoad = true
        guard let entry = editingEntry else {
            if let lastWeight = store.latestEntry?.weightKg {
                weightText = weightUnit.input(lastWeight)
            }
            return
        }
        date = entry.date
        weightText = weightUnit.input(entry.weightKg)
        for site in BodyMeasurementSite.allCases {
            if let value = entry.measurement(site) {
                measurementText[site.rawValue] = String(format: "%.4f", unit.display(value))
            }
        }
        notes = entry.notes
        for angle in PhotoAngle.allCases {
            if let img = store.loadImage(filename: entry.filename(for: angle)) {
                images[angle] = img
            }
        }
    }

    private func save() {
        guard let enteredWeight = NumberParser.parseDouble(weightText), enteredWeight.isFinite,
              weightUnit.canonical(enteredWeight) > 20, weightUnit.canonical(enteredWeight) < 350 else {
            errorMessage = String(localized: "يرجى إدخال وزن صحيح (بين 20 و 350 كغم).") + " (\(weightUnit.formatted(20)) – \(weightUnit.formatted(350)))"
            return
        }
        let converted = weightUnit.canonical(enteredWeight)
        let weight: Double
        if let old = editingEntry?.weightKg, abs(old - converted) < 0.0001 { weight = old }
        else { weight = converted }

        var measurements: [String: Double] = [:]
        for site in BodyMeasurementSite.allCases {
            let input = (measurementText[site.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if input.isEmpty { continue }
            guard let value = NumberParser.parseDouble(input), value.isFinite,
                  unit.canonical(value) > 0, unit.canonical(value) <= 500 else {
                measurementsExpanded = true
                errorMessage = String(localized: "أدخل قياساً موجباً صحيحاً أو اتركه فارغاً.") + " " + site.title
                return
            }
            let cm = unit.canonical(value)
            if let old = editingEntry?.measurement(site), abs(old - cm) < 0.0002 {
                measurements[site.rawValue] = old
            } else { measurements[site.rawValue] = cm }
        }

        if let existing = editingEntry {
            var updates: [PhotoAngle: UIImage?] = [:]
            for angle in modifiedAngles {
                updates[angle] = .some(images[angle])
            }
            guard store.updateEntry(
                existing,
                date: date,
                weightKg: weight,
                bodyFatPercent: existing.bodyFatPercent,
                measurementsCm: measurements,
                notes: notes,
                updatedImages: updates
            ) else {
                errorMessage = String(localized: "تعذّر حفظ التسجيل. حاول مجدداً.")
                return
            }
        } else {
            guard store.addEntry(
                date: date,
                weightKg: weight,
                bodyFatPercent: nil,
                measurementsCm: measurements,
                notes: notes,
                images: images
            ) else {
                errorMessage = String(localized: "تعذّر حفظ التسجيل. حاول مجدداً.")
                return
            }
        }
        dismiss()
    }
}
