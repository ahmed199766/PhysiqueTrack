import AVKit
import PDFKit
import SwiftUI
import UIKit

struct CommercialExportsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.layoutDirection) private var direction
    @AppStorage("weightUnit") private var weightUnit = WeightUnit.kg.rawValue
    @AppStorage("bodyMeasurementUnit") private var measurementUnit = BodyMeasurementUnit.cm.rawValue
    @State private var format: CommercialExportFormat
    @State private var angle: PhotoAngle
    @State private var from: Date = Calendar.current.date(byAdding: .day, value: -90, to: .now) ?? .now
    @State private var through = Date()
    @State private var beforeID: UUID?
    @State private var afterID: UUID?
    @State private var aspect = CommercialAspect.portrait
    @State private var resolution = 720
    @State private var speed = 1.0
    @State private var title = ""
    @State private var layout = CommercialLayout.sideBySide
    @State private var background = CommercialBackground.graphite
    @State private var spacing = 30.0
    @State private var crop = false
    @State private var horizontal = 0.0
    @State private var vertical = 0.0
    @State private var dates = true
    @State private var weights = false
    @State private var measurements = false
    @State private var blur = false
    @State private var reportPhotos = false
    @State private var name = ""
    @State private var noteIDs: Set<UUID> = []
    @State private var task: Task<Void, Never>?
    @State private var generation: UUID?
    @State private var fraction = 0.0
    @State private var preview: ExportPreview?
    @State private var previewURL: URL?
    @State private var paywall = false
    @State private var message: String?

    init(initialFormat: CommercialExportFormat = .video, beforeID: UUID? = nil,
         afterID: UUID? = nil, initialAngle: PhotoAngle = .front) {
        _format = State(initialValue: initialFormat)
        _beforeID = State(initialValue: beforeID)
        _afterID = State(initialValue: afterID)
        _angle = State(initialValue: initialAngle)
    }

    private var calendar: Calendar { .current }
    private var inRange: [ProgressEntry] {
        guard from <= (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: through)) ?? through) else { return [] }
        let start = calendar.startOfDay(for: from)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: through)) ?? through
        return store.sortedChronological.filter { $0.date >= start && $0.date < end }
    }
    private var photoEntries: [ProgressEntry] {
        store.sortedChronological.filter { $0.filename(for: angle) != nil }
    }
    private var pair: [ProgressEntry] {
        let start = photoEntries.first { $0.id == beforeID } ?? photoEntries.first
        let end = photoEntries.first { $0.id == afterID } ?? photoEntries.last
        guard let start, let end, start.id != end.id else { return [] }
        return [start, end]
    }
    private var selected: [ProgressEntry] {
        switch format {
        case .comparison: return pair
        case .video: return inRange.filter { $0.filename(for: angle) != nil }
        case .report: return inRange
        }
    }
    private var canBuild: Bool { format == .report ? !selected.isEmpty : selected.count >= 2 }
    private var running: Bool { generation != nil }
    private var rtl: Bool { direction == .rightToLeft }
    private func l(_ key: String) -> String { CommercialText.get(key) }

    var body: some View {
        Form {
            Section {
                Picker(l("format"), selection: $format) {
                    ForEach(CommercialExportFormat.allCases) { value in Text(value.title).tag(value) }
                }
                if format != .report || reportPhotos {
                    Picker(l("angle"), selection: $angle) {
                        ForEach(PhotoAngle.allCases) { value in Text(value.arabicTitle).tag(value) }
                    }
                }
                if format == .comparison {
                    entryPicker("before", selection: $beforeID)
                    entryPicker("after", selection: $afterID)
                } else {
                    DatePicker(l("from"), selection: $from, in: ...through, displayedComponents: .date)
                    DatePicker(l("through"), selection: $through, in: from..., displayedComponents: .date)
                }
            }
            .disabled(running)
            Section(l("options")) {
                switch format {
                case .video: videoControls
                case .comparison: imageControls
                case .report: reportControls
                }
                Toggle(l("weight"), isOn: $weights)
                if format != .report { Toggle(l("date"), isOn: $dates) }
                if format != .comparison { Toggle(l("measurements"), isOn: $measurements) }
                if format != .report || reportPhotos {
                    Toggle(l("blur"), isOn: $blur)
                    if blur {
                        Text(l("blurCaution")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(running)
            if format == .report {
                Section(l("notes")) {
                    let notes = inRange.filter { !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    if notes.isEmpty { Text(l("noNotes")).foregroundStyle(.secondary) }
                    ForEach(notes) { entry in
                        Toggle(isOn: Binding(get: { noteIDs.contains(entry.id) },
                                             set: { enabled in
                            if enabled { noteIDs.insert(entry.id) } else { noteIDs.remove(entry.id) }
                        })) {
                            VStack(alignment: .leading) {
                                Text(entry.date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline)
                                Text(entry.notes).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .disabled(running)
            }
            Section {
                if running {
                    ProgressView(value: fraction)
                        .accessibilityLabel(l("generating"))
                    Button(l("cancel"), role: .cancel, action: cancelWork)
                } else if !pro.unlocked {
                    Button { paywall = true } label: {
                        Label(l("unlock"), systemImage: "lock.open")
                    }
                } else {
                    Button {
                        Task {
                            await pro.refreshEntitlement()
                            guard !Task.isCancelled else { return }
                            if pro.unlocked { generate() } else { paywall = true }
                        }
                    } label: {
                        Label(l("preview"), systemImage: "eye")
                    }
                    .disabled(!canBuild)
                    if !canBuild {
                        Text(l(format == .report ? "noEntries" : "tooFew"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(l("localOnly"))
            }
        }
        .navigationTitle(l("exports"))
        .sheet(isPresented: $paywall) { NavigationStack { ProPaywall() } }
        .sheet(item: $preview, onDismiss: clearPreview) { item in
            CommercialPreviewView(document: item)
        }
        .alert(l("error"), isPresented: Binding(get: { message != nil },
                                                set: { if !$0 { message = nil } })) {
            Button(l("close"), role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .onAppear { CommercialExportFiles.removeStale() }
        .onChange(of: format) { _ in
            weights = false
            measurements = false
            blur = false
        }
        .onDisappear { cancelWork(); clearPreview() }
        .onChange(of: pro.unlocked) { unlocked in
            if !unlocked { cancelWork(); clearPreview() }
        }
    }

    private func entryPicker(_ key: String, selection: Binding<UUID?>) -> some View {
        Picker(l(key), selection: selection) {
            Text(l("automatic")).tag(nil as UUID?)
            ForEach(photoEntries) { entry in
                Text(entry.date.formatted(date: .abbreviated, time: .shortened)).tag(Optional(entry.id))
            }
        }
    }

    private var videoControls: some View {
        Group {
            Picker(l("ratio"), selection: $aspect) {
                Text(verbatim: "9:16").tag(CommercialAspect.portrait)
                Text(verbatim: "16:9").tag(CommercialAspect.landscape)
                Text(verbatim: "1:1").tag(CommercialAspect.square)
            }
            Picker(l("resolution"), selection: $resolution) {
                Text(verbatim: "720p").tag(720)
                Text(verbatim: "1080p").tag(1080)
            }
            Picker(l("speed"), selection: $speed) {
                ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { value in
                    Text(verbatim: "\(value.formatted(.number.precision(.fractionLength(0...1))))×").tag(value)
                }
            }
            TextField(l("videoTitle"), text: $title)
        }
    }
    private var imageControls: some View {
        Group {
            Picker(l("layout"), selection: $layout) {
                ForEach(CommercialLayout.allCases) { value in Text(value.title).tag(value) }
            }
            Picker(l("background"), selection: $background) {
                ForEach(CommercialBackground.allCases) { value in
                    Label(l(value.rawValue), systemImage: "circle.fill")
                        .foregroundStyle(Color(uiColor: value.color)).tag(value)
                }
            }
            slider("spacing", value: $spacing, range: 0...100, step: 5)
            Toggle(l("crop"), isOn: $crop)
            if crop {
                slider("horizontal", value: $horizontal, range: -1...1, step: 0.05)
                slider("verticalAlignment", value: $vertical, range: -1...1, step: 0.05)
            }
        }
    }
    private var reportControls: some View {
        Group {
            Toggle(l("photos"), isOn: $reportPhotos)
            TextField(l("name"), text: $name)
        }
    }
    private func slider(_ key: String, value: Binding<Double>,
                        range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l(key))
            Slider(value: value, in: range, step: step) { Text(l(key)) }
        }
    }

    @MainActor private func generate() {
        guard pro.unlocked, canBuild, !running else { return }
        clearPreview()
        let unit = WeightUnit(rawValue: weightUnit) ?? .kg
        let tape = BodyMeasurementUnit(rawValue: measurementUnit) ?? .cm
        let chron = photoEntries
        let urls = store.timelapsePhotos(for: angle)
        let byID = Dictionary(zip(chron, urls).map { ($0.0.id, $0.1) },
                              uniquingKeysWith: { first, _ in first })
        let entries = selected
        guard let first = entries.first, let last = entries.last else { return }
        func shot(_ entry: ProgressEntry, photoEntry: ProgressEntry?) -> CommercialShot {
            CommercialShot(date: entry.date.formatted(date: .abbreviated, time: .omitted),
                           weight: unit.formatted(entry.weightKg),
                           measurements: measurements ? BodyMeasurementSite.allCases.compactMap { site in
                entry.measurement(site).flatMap { $0.isFinite ? "\(site.title): \(tape.formatted($0))" : nil }
            } : [], imageURL: photoEntry.flatMap { byID[$0.id] },
                           photoDate: photoEntry.map { $0.date.formatted(date: .abbreviated, time: .omitted) })
        }
        let sources: [CommercialShot]
        if format == .video {
            sources = entries.map { shot($0, photoEntry: $0) }
        } else if format == .report {
            let withPhotos = entries.filter { byID[$0.id] != nil }
            sources = [shot(first, photoEntry: withPhotos.first), shot(last, photoEntry: withPhotos.last)]
        } else {
            sources = [shot(first, photoEntry: first), shot(last, photoEntry: last)]
        }
        let earliest = from.formatted(date: .abbreviated, time: .omitted)
        let latest = through.formatted(date: .abbreviated, time: .omitted)
        let video = CommercialVideoOptions(size: aspect.size(shortSide: resolution), seconds: 1 / speed,
                                            title: String(title.prefix(100)), dates: dates, weight: weights,
                                            measurements: measurements, blur: blur)
        let jpg = CommercialImageOptions(layout: layout, background: background, spacing: CGFloat(spacing), crop: crop,
                                          horizontal: CGFloat(horizontal), vertical: CGFloat(vertical), dates: dates,
                                          weight: weights, blur: blur)
        let pdf = CommercialPDFOptions(dates: "\(earliest)  —  \(latest)", name: String(name.prefix(100)),
                                       photos: reportPhotos, weight: weights, blur: blur,
                                       trend: weights ? entries.map { unit.display($0.weightKg) }.filter { $0.isFinite } : [],
                                       changes: measurements ? BodyMeasurementSite.allCases.compactMap { site in
            guard let start = first.measurement(site), let end = last.measurement(site),
                  start.isFinite, end.isFinite else { return nil }
            let diff = end - start
            return "\(site.title): \(tape.formatted(start)) → \(tape.formatted(end))  (\(diff > 0 ? "+" : "")\(tape.formatted(diff)))"
        } : [], notes: entries.filter { noteIDs.contains($0.id) }.map {
            "\($0.date.formatted(date: .abbreviated, time: .omitted))\n\($0.notes)"
        }, rtl: rtl)
        let alignSide = angle == .side
        let chosen = format
        let rightToLeft = rtl
        let token = UUID()
        generation = token
        fraction = 0
        task = Task {
            let engine = Task.detached(priority: .userInitiated) { () throws -> URL in
                switch chosen {
                case .video:
                    return try await CommercialRenderer.video(shots: sources, options: video, rtl: rightToLeft) { value in
                        await MainActor.run {
                            if generation == token { fraction = value }
                        }
                    }
                case .comparison:
                    return try CommercialRenderer.comparison(shots: sources, options: jpg, rtl: rightToLeft, alignSide: alignSide)
                case .report:
                    return try CommercialRenderer.report(shots: sources, options: pdf)
                }
            }
            do {
                let output = try await withTaskCancellationHandler(operation: { try await engine.value },
                                                                    onCancel: { engine.cancel() })
                guard !Task.isCancelled, generation == token, pro.unlocked else {
                    CommercialExportFiles.remove(output)
                    return
                }
                generation = nil
                task = nil
                previewURL = output
                preview = ExportPreview(format: chosen, url: output)
            } catch {
                guard generation == token else { return }
                generation = nil
                task = nil
                if !(error is CancellationError) {
                    message = l((error as? CommercialExportError) == .face ? "faceError" : "renderError")
                }
            }
        }
    }

    private func cancelWork() {
        task?.cancel()
        task = nil
        generation = nil
    }
    private func clearPreview() {
        preview = nil
        CommercialExportFiles.remove(previewURL)
        previewURL = nil
    }
}

private struct ExportPreview: Identifiable {
    let id = UUID()
    let format: CommercialExportFormat
    let url: URL
}

private struct CommercialPreviewView: View {
    @EnvironmentObject private var pro: ProAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    private var hidesPreview: Bool { appLockEnabled && phase != .active }
    let document: ExportPreview
    @State private var player: AVPlayer?
    @State private var sharing = false
    private func l(_ key: String) -> String { CommercialText.get(key) }

    var body: some View {
        NavigationStack {
            Group {
                switch document.format {
                case .video:
                    if let player { VideoPlayer(player: player) } else { ProgressView() }
                case .comparison:
                    if let image = UIImage(contentsOfFile: document.url.path) {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(l("comparison"))
                    }
                case .report:
                    CommercialPDFPreview(url: document.url)
                }
            }
            .opacity(hidesPreview ? 0 : 1)
            .accessibilityHidden(hidesPreview)
            .overlay {
                if hidesPreview { Color.black.ignoresSafeArea().accessibilityHidden(true) }
            }
            .navigationTitle(l("preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(l("close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            await pro.refreshEntitlement()
                            guard !Task.isCancelled, pro.unlocked, phase == .active else { return }
                            player?.pause()
                            sharing = true
                        }
                    } label: { Label(l("share"), systemImage: "square.and.arrow.up") }
                    .disabled(!pro.unlocked)
                }
            }
            .sheet(isPresented: $sharing, onDismiss: { dismiss() }) {
                CommercialShareSheet(url: document.url) { sharing = false }
            }
            .onAppear {
                if document.format == .video { player = AVPlayer(url: document.url) }
            }
            .onDisappear { player?.pause() }
            .onChange(of: phase) {
                if $0 != .active { player?.pause() }
                if $0 == .background && appLockEnabled { sharing = false }
            }
            .onChange(of: pro.unlocked) { if !$0 { dismiss() } }
        }
    }
}

private struct CommercialPDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct CommercialShareSheet: UIViewControllerRepresentable {
    let url: URL
    let didFinish: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            DispatchQueue.main.async { didFinish() }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
