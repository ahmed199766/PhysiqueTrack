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
                Section("القياسات") {
                    DatePicker("التاريخ", selection: $date, displayedComponents: .date)

                    HStack {
                        Text(String(localized: "الوزن") + " (\(weightUnit.rawValue))")
                        Spacer()
                        TextField(weightUnit.rawValue, text: $weightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.leading)
                            .frame(width: 110)
                    }

                }

                Section {
                    ForEach(BodyMeasurementSite.allCases) { site in
                        HStack {
                            Text(site.title)
                            Spacer()
                            TextField(unit.rawValue, text: Binding(
                                get: { measurementText[site.rawValue] ?? "" },
                                set: { measurementText[site.rawValue] = $0 }
                            ))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 95)
                            Text(unit.rawValue).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("قياسات الجسم (اختيارية)")
                } footer: {
                    Text("قِس بنفس المكان والظروف كل مرة. اترك القياسات غير المعروفة فارغة.")
                }

                Section {
                    ForEach(PhotoAngle.allCases) { angle in
                        photoSlotRow(for: angle)
                    }
                } header: {
                    Text("صور التطور (تُحفظ داخل التطبيق فقط)")
                } footer: {
                    Text("كاميرا التطابق تعرض آخر صورة التقطتها بنفس الزاوية بشفافية لمساعدتك على الوقوف بنفس المسافة.")
                }

                Section("ملاحظات") {
                    TextField("مثال: صباحاً قبل الإفطار، إضاءة طبيعية...", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }

                if let error = errorMessage {
                    Section {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                }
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

        HStack(spacing: 12) {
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

                HStack(spacing: 10) {
                    Button {
                        activeCameraAngle = angle
                    } label: {
                        Label("كاميرا", systemImage: "camera.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(selection: pickerBinding, matching: .images) {
                        Label("استيراد", systemImage: "photo")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if currentImg != nil {
                        Button(role: .destructive) {
                            images.removeValue(forKey: angle)
                            modifiedAngles.insert(angle)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundColor(.red)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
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
