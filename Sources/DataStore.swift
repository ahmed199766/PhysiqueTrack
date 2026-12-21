import Foundation
import UIKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DataStore: ObservableObject {
    @Published private(set) var entries: [ProgressEntry] = []
    private var storageReady = false

    private let fileManager = FileManager.default
    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var entriesFileURL: URL {
        documentsURL.appendingPathComponent("progress_entries.json")
    }
    private var photosDirectoryURL: URL {
        documentsURL.appendingPathComponent("ProgressPhotos", isDirectory: true)
    }

    init() {
        ensurePhotosDirectory()
        loadEntries()
        protectLocalData()
    }

    private func ensurePhotosDirectory() {
        if !fileManager.fileExists(atPath: photosDirectoryURL.path) {
            try? fileManager.createDirectory(at: photosDirectoryURL, withIntermediateDirectories: true)
        }
    }

    func loadEntries() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let data = try Data(contentsOf: entriesFileURL)
            let decoded = try decoder.decode([ProgressEntry].self, from: data)
            entries = decoded.sorted { $0.date > $1.date }
            storageReady = true
        } catch CocoaError.fileReadNoSuchFile {
            entries = []
            storageReady = true
        } catch {
            // Locked or unreadable data is not an empty database; never overwrite it.
            storageReady = false
        }
    }

    func retryProtectedStorageIfNeeded() {
        guard !storageReady, UIApplication.shared.isProtectedDataAvailable else { return }
        ensurePhotosDirectory()
        loadEntries()
        protectLocalData()
    }

    private func persistEntries(_ staged: [ProgressEntry]) throws {
        guard storageReady else { throw CocoaError(.fileWriteUnknown) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(staged).write(to: entriesFileURL, options: [.atomic, .completeFileProtection])
        entries = staged
        protectLocalData()
        refreshAutomaticBackup()
    }

    @Published private(set) var automaticBackupError: String?
    @Published private(set) var lastAutomaticBackup: Date?

    private func protectLocalData() {
        for var url in [photosDirectoryURL, entriesFileURL] where fileManager.fileExists(atPath: url.path) {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    func refreshAutomaticBackup() {
        guard LocalBackupVault.isEnabled else { return }
        do {
            try LocalBackupVault.save(createBackupData())
            lastAutomaticBackup = Date()
            automaticBackupError = nil
        } catch {
            automaticBackupError = error.localizedDescription
        }
    }

    // MARK: - Image Storage

    func saveImage(_ image: UIImage) -> String? {
        ensurePhotosDirectory()
        let normalized = image.normalizedUp(maxDimension: 1600)
        guard let jpegData = normalized.jpegData(compressionQuality: 0.82) else { return nil }
        let filename = "\(UUID().uuidString).jpg"
        let url = photosDirectoryURL.appendingPathComponent(filename)
        do {
            try jpegData.write(to: url, options: [.atomic, .completeFileProtection])
            return filename
        } catch {
            return nil
        }
    }

    func loadImage(filename: String?) -> UIImage? {
        guard let filename = filename else { return nil }
        let url = photosDirectoryURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func deleteImage(filename: String) {
        let url = photosDirectoryURL.appendingPathComponent(filename)
        try? fileManager.removeItem(at: url)
    }

    // MARK: - Entry CRUD

    @discardableResult
    func addEntry(
        date: Date, weightKg: Double, bodyFatPercent: Double?,
        measurementsCm: [String: Double] = [:], notes: String, images: [PhotoAngle: UIImage]
    ) -> Bool {
        var filenames: [String: String] = [:]
        do {
            for (angle, img) in images {
                guard let name = saveImage(img) else { throw CocoaError(.fileWriteUnknown) }
                filenames[angle.rawValue] = name
            }
            let entry = ProgressEntry(date: date, weightKg: weightKg, bodyFatPercent: bodyFatPercent,
                measurementsCm: measurementsCm, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), photoFilenames: filenames)
            try persistEntries((entries + [entry]).sorted { $0.date > $1.date })
            return true
        } catch {
            for name in filenames.values { deleteImage(filename: name) }
            return false
        }
    }

    @discardableResult
    func updateEntry(
        _ existing: ProgressEntry, date: Date, weightKg: Double,
        bodyFatPercent: Double?, measurementsCm: [String: Double] = [:], notes: String, updatedImages: [PhotoAngle: UIImage?]
    ) -> Bool {
        guard let idx = entries.firstIndex(where: { $0.id == existing.id }) else { return false }
        var staged = entries
        var filenames = staged[idx].photoFilenames
        var created: [String] = []
        var replaced: [String] = []
        do {
            for angle in PhotoAngle.allCases {
                if let maybeImage = updatedImages[angle] {
                    if let old = filenames.removeValue(forKey: angle.rawValue) { replaced.append(old) }
                    if let image = maybeImage {
                        guard let name = saveImage(image) else { throw CocoaError(.fileWriteUnknown) }
                        filenames[angle.rawValue] = name
                        created.append(name)
                    }
                }
            }
            staged[idx].date = date
            staged[idx].weightKg = weightKg
            staged[idx].bodyFatPercent = bodyFatPercent
            staged[idx].measurementsCm = measurementsCm
            staged[idx].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            staged[idx].photoFilenames = filenames
            try persistEntries(staged.sorted { $0.date > $1.date })
            for name in replaced { deleteImage(filename: name) }
            return true
        } catch {
            for name in created { deleteImage(filename: name) }
            return false
        }
    }

    @discardableResult
    func deleteEntry(_ entry: ProgressEntry) -> Bool {
        guard let current = entries.first(where: { $0.id == entry.id }) else { return false }
        do {
            try persistEntries(entries.filter { $0.id != entry.id })
            for filename in current.photoFilenames.values { deleteImage(filename: filename) }
            return true
        } catch { return false }
    }

    // MARK: - Helpers & Stats

    func latestPhoto(for angle: PhotoAngle, excluding entryId: UUID? = nil) -> UIImage? {
        for entry in entries {
            if let excluded = entryId, entry.id == excluded { continue }
            if let name = entry.filename(for: angle), let img = loadImage(filename: name) {
                return img
            }
        }
        return nil
    }

    var sortedChronological: [ProgressEntry] {
        entries.sorted { $0.date < $1.date }
    }

    func timelapsePhotos(for angle: PhotoAngle) -> [URL] {
        sortedChronological.compactMap { entry in
            entry.filename(for: angle).map { photosDirectoryURL.appendingPathComponent($0) }
        }
    }

    var latestEntry: ProgressEntry? {
        entries.first
    }

    var firstEntry: ProgressEntry? {
        entries.last
    }

    var totalWeightChange: Double? {
        guard let first = firstEntry, let latest = latestEntry, entries.count >= 2 else { return nil }
        return latest.weightKg - first.weightKg
    }

    var totalPhotoCount: Int {
        entries.reduce(0) { $0 + $1.photoFilenames.count }
    }

    // MARK: - Backup & Restore

    func createBackupData() throws -> Data {
        guard storageReady else { throw CocoaError(.fileReadCorruptFile) }
        var imagesMap: [String: String] = [:]
        for entry in entries {
            for filename in entry.photoFilenames.values {
                let url = photosDirectoryURL.appendingPathComponent(filename)
                let data = try Data(contentsOf: url)
                imagesMap[filename] = data.base64EncodedString()
            }
        }
        let payload = BackupPayload(entries: entries, imagesBase64: imagesMap)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    func importBackupData(_ data: Data) throws -> Int {
        guard storageReady else { throw CocoaError(.fileReadCorruptFile) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(BackupPayload.self, from: data)
        ensurePhotosDirectory()

        guard payload.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        var staged = entries
        var seen = Set(entries.map(\.id))
        var written: [URL] = []
        var importedCount = 0
        do {
            for var entry in payload.entries {
                if !seen.insert(entry.id).inserted { continue }
                guard entry.weightKg.isFinite, entry.weightKg > 0,
                      (entry.bodyFatPercent.map({ $0.isFinite && (0...100).contains($0) }) ?? true),
                      (entry.measurementsCm?.values.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 500 }) ?? true) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                var filenames: [String: String] = [:]
                for (angle, name) in entry.photoFilenames {
                    guard PhotoAngle(rawValue: angle) != nil,
                          let base64 = payload.imagesBase64[name],
                          let bytes = Data(base64Encoded: base64),
                          UIImage(data: bytes) != nil else { throw CocoaError(.fileReadCorruptFile) }
                    let newName = "\(UUID().uuidString).jpg"
                    let url = photosDirectoryURL.appendingPathComponent(newName)
                    try bytes.write(to: url, options: [.atomic, .completeFileProtection])
                    written.append(url)
                    filenames[angle] = newName
                }
                entry.photoFilenames = filenames
                staged.append(entry)
                importedCount += 1
            }
            staged.sort { $0.date > $1.date }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(staged).write(to: entriesFileURL, options: [.atomic, .completeFileProtection])
            entries = staged
            protectLocalData()
            refreshAutomaticBackup()
            return importedCount
        } catch {
            for url in written { try? fileManager.removeItem(at: url) }
            throw error
        }
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
