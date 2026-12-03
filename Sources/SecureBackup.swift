import SwiftUI
import Foundation
import CryptoKit
import CommonCrypto
import Security
import UniformTypeIdentifiers

enum SecureBackupError: LocalizedError {
    case password, invalid, keychain
    var errorDescription: String? {
        switch self {
        case .password: return String(localized: "استخدم عبارة مرور من 12 حرفاً على الأقل.")
        case .invalid: return String(localized: "عبارة المرور غير صحيحة أو النسخة تالفة.")
        case .keychain: return String(localized: "تعذّر الوصول إلى مفتاح النسخة المحلية.")
        }
    }
}

enum BackupCipher {
    private static let rounds: UInt32 = 600_000
    private struct Envelope: Codable {
        let format: String
        let salt: Data
        let sealed: Data
    }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        guard password.count >= 12 else { throw SecureBackupError.password }
        let bytes = Array(password.utf8)
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { keyBytes in
            salt.withUnsafeBytes { saltBytes in
                bytes.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.bindMemory(to: Int8.self).baseAddress, bytes.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        keyBytes.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw SecureBackupError.invalid }
        return SymmetricKey(data: key)
    }

    static func seal(_ data: Data, password: String) throws -> Data {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let key = try derive(password, salt: salt)
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw SecureBackupError.invalid }
        return try JSONEncoder().encode(Envelope(format: "PhysiqueTrack-AESGCM-PBKDF2-v1", salt: salt, sealed: combined))
    }

    static func open(_ data: Data, password: String) throws -> Data {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.format == "PhysiqueTrack-AESGCM-PBKDF2-v1", envelope.salt.count == 16 else {
            throw SecureBackupError.invalid
        }
        let key = try derive(password, salt: envelope.salt)
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key)
        } catch { throw SecureBackupError.invalid }
    }

    static func isEncrypted(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(Envelope.self, from: data))?.format == "PhysiqueTrack-AESGCM-PBKDF2-v1"
    }
}

// Device-only encrypted snapshot. No iCloud or network APIs.
enum LocalBackupVault {
    private static let service = "comphysiquetrackapp.localbackup.v1"
    private static var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "snapshot",
         kSecAttrSynchronizable as String: false]
    }
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "localAutomaticBackupEnabled") }

    private static func key() throws -> SymmetricKey {
        var query = keyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count == 32 else { throw SecureBackupError.keychain }
        return SymmetricKey(data: data)
    }

    private static func snapshotURL() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        var directory = base.appendingPathComponent("LocalProtectedBackup", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("snapshot.enc")
    }

    static func enable() throws {
        if !isEnabled {
            var query = keyQuery
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let key = SymmetricKey(size: .bits256)
            query[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            let status = SecItemAdd(query as CFDictionary, nil)
            guard status == errSecSuccess || status == errSecDuplicateItem else { throw SecureBackupError.keychain }
            _ = try self.key()
            UserDefaults.standard.set(true, forKey: "localAutomaticBackupEnabled")
        }
    }

    static func disable() throws {
        let url = try snapshotURL()
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let status = SecItemDelete(keyQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecureBackupError.keychain }
        UserDefaults.standard.set(false, forKey: "localAutomaticBackupEnabled")
    }

    static func save(_ data: Data) throws {
        let key = try key()
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw SecureBackupError.invalid }
        try combined.write(to: snapshotURL(), options: [.atomic, .completeFileProtection])
    }

    static func load() throws -> Data {
        let data = try Data(contentsOf: snapshotURL())
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key())
    }

    static func lastDate() -> Date? {
        guard let url = try? snapshotURL() else { return nil }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

struct SecureBackupView: View {
    @EnvironmentObject private var store: DataStore
    @State private var password = ""
    @State private var confirm = ""
    @State private var importing = false
    @State private var exporting = false
    @State private var document = ExportDataDocument()
    @State private var pendingEncrypted: Data?
    @State private var importPassword = ""
    @State private var message = ""
    @State private var automatic = LocalBackupVault.isEnabled
    @State private var working = false
    @State private var confirmRestore = false

    var body: some View {
        Form {
            Section("تصدير نسخة احتياطية مشفرة") {
                SecureField("عبارة المرور", text: $password)
                SecureField("تأكيد عبارة المرور", text: $confirm)
                Text("احتفظ بعبارة المرور خارج التطبيق. لا يمكننا استعادتها.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("احفظ الملف في مكان خاص لا على iCloud.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("تصدير نسخة احتياطية (مع الصور)") { exportBackup() }
                    .disabled(password.count < 12 || password != confirm || working)
            }
            Section("استيراد نسخة احتياطية") {
                Button("اختيار ملف") { importing = true }.disabled(working)
                if pendingEncrypted != nil {
                    SecureField("عبارة المرور", text: $importPassword)
                    Button("فك التشفير والاستيراد") { decryptImport() }
                        .disabled(importPassword.count < 12 || working)
                    Button("إلغاء", role: .cancel) {
                        pendingEncrypted = nil; importPassword = ""
                    }
                }
                Text("النسخ القديمة غير المشفرة مدعومة. الاستيراد يضيف التسجيلات الجديدة فقط.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("النسخ التلقائي المحلي") {
                Toggle("حفظ تلقائي على الجهاز", isOn: Binding(get: { automatic }, set: { setAutomatic($0) }))
                Text("نسخة مشفرة على هذا الجهاز فقط بعد كل حفظ. حذف التطبيق يحذفها أيضاً؛ صدّر نسخة منفصلة للنقل.")
                    .font(.footnote).foregroundStyle(.secondary)
                if automatic {
                    if let last = store.lastAutomaticBackup ?? LocalBackupVault.lastDate() {
                        Text("آخر نسخة").font(.caption)
                        Text(last, style: .relative)
                    }
                    if let error = store.automaticBackupError {
                        Text(error).foregroundStyle(.red)
                    }
                    Button("إنشاء نسخة الآن") { store.refreshAutomaticBackup() }
                    Button("استعادة النسخة المحلية") { confirmRestore = true }
                }
            }
            if working { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }
        .navigationTitle("النسخ الاحتياطي المشفر")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "PhysiqueTrack-Encrypted-Backup") {
            switch $0 {
            case .success: message = String(localized: "تم حفظ النسخة الاحتياطية بنجاح.")
            case .failure(let error): message = error.localizedDescription
            }
            document = ExportDataDocument()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                if BackupCipher.isEncrypted(data) {
                    pendingEncrypted = data
                    importPassword = ""
                } else { finishImport(data) }
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog("استعادة النسخة المحلية", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("استيراد نسخة احتياطية") {
                do { finishImport(try LocalBackupVault.load()) }
                catch { message = error.localizedDescription }
            }
        } message: { Text("الاستيراد يضيف التسجيلات المفقودة ولا يستبدل التسجيلات الحالية.") }
    }

    private func exportBackup() {
        working = true
        let secret = password
        Task { @MainActor in
            defer { working = false }
            do {
                let plain = try store.createBackupData()
                let sealed = try await Task.detached(priority: .userInitiated) {
                    try BackupCipher.seal(plain, password: secret)
                }.value
                document = ExportDataDocument(data: sealed)
                password = ""; confirm = ""
                exporting = true
            } catch { message = error.localizedDescription }
        }
    }

    private func decryptImport() {
        guard let encrypted = pendingEncrypted else { return }
        working = true
        let secret = importPassword
        Task { @MainActor in
            defer { working = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try BackupCipher.open(encrypted, password: secret)
                }.value
                finishImport(data)
                pendingEncrypted = nil; importPassword = ""
            } catch { message = error.localizedDescription }
        }
    }

    private func finishImport(_ data: Data) {
        do {
            let count = try store.importBackupData(data)
            message = String(localized: "تم استيراد \(count) تسجيل بنجاح.")
        } catch { message = error.localizedDescription }
    }

    private func setAutomatic(_ value: Bool) {
        do {
            if value { try LocalBackupVault.enable(); store.refreshAutomaticBackup() }
            else { try LocalBackupVault.disable() }
            automatic = LocalBackupVault.isEnabled
        } catch {
            automatic = LocalBackupVault.isEnabled
            message = error.localizedDescription
        }
    }
}
