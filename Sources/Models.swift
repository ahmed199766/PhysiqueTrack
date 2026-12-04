import Foundation
import UIKit

enum PhotoAngle: String, CaseIterable, Codable, Identifiable {
    case front
    case side
    case back

    var id: String { rawValue }

    var arabicTitle: String {
        switch self {
        case .front: return String(localized: "أمامي")
        case .side: return String(localized: "جانبي")
        case .back: return String(localized: "خلفي")
        }
    }

    var systemImage: String {
        switch self {
        case .front: return "figure.stand"
        case .side: return "figure.walk"
        case .back: return "person.crop.rectangle"
        }
    }
}

struct ProgressEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var weightKg: Double
    // Legacy data retained for existing backups.
    var bodyFatPercent: Double?
    var measurementsCm: [String: Double]? = nil
    var notes: String = ""
    /// Maps PhotoAngle.rawValue -> filename inside Documents/ProgressPhotos
    var photoFilenames: [String: String] = [:]

    func measurement(_ site: BodyMeasurementSite) -> Double? { measurementsCm?[site.rawValue] }

    func filename(for angle: PhotoAngle) -> String? {
        photoFilenames[angle.rawValue]
    }
}

struct BackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var entries: [ProgressEntry]
    /// Maps filename -> base64 encoded JPEG data
    var imagesBase64: [String: String]
}

enum AppThemeOption: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return String(localized: "داكن")
        case .light: return String(localized: "فاتح")
        case .system: return String(localized: "حسب النظام")
        }
    }
}

enum NumberParser {
    static func parseDouble(_ raw: String) -> Double? {
        let arabicDigits: [Character: Character] = [
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
            "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4",
            "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9",
            "،": ".", ",": ".", "٫": "."
        ]
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .map { arabicDigits[$0] ?? $0 }
        return Double(String(cleaned))
    }

    static func formatWeight(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    static func formatPercent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }
}

extension UIImage {
    func normalizedUp(maxDimension: CGFloat = 1600) -> UIImage {
        let longest = max(size.width, size.height)
        let scaleFactor = longest > maxDimension ? (maxDimension / longest) : 1.0
        let newSize = CGSize(width: size.width * scaleFactor, height: size.height * scaleFactor)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}


enum BodyMeasurementUnit: String, CaseIterable, Identifiable {
    case cm, inch = "in"
    var id: String { rawValue }
    var title: String {
        self == .cm ? String(localized: "سنتيمتر (cm)") : String(localized: "إنش (in)")
    }
    func display(_ cm: Double) -> Double { self == .inch ? cm / 2.54 : cm }
    func canonical(_ value: Double) -> Double { self == .inch ? value * 2.54 : value }
    func formatted(_ cm: Double) -> String {
        "\(display(cm).formatted(.number.precision(.fractionLength(0...2)))) \(rawValue)"
    }
}

enum BodyMeasurementSite: String, CaseIterable, Identifiable {
    case neck, chest, waist, hips, leftArm, rightArm, leftThigh, rightThigh, leftCalf, rightCalf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .neck: return String(localized: "الرقبة")
        case .chest: return String(localized: "الصدر")
        case .waist: return String(localized: "الخصر")
        case .hips: return String(localized: "الورك")
        case .leftArm: return String(localized: "العضد الأيسر")
        case .rightArm: return String(localized: "العضد الأيمن")
        case .leftThigh: return String(localized: "الفخذ الأيسر")
        case .rightThigh: return String(localized: "الفخذ الأيمن")
        case .leftCalf: return String(localized: "ربلة الساق اليسرى")
        case .rightCalf: return String(localized: "ربلة الساق اليمنى")
        }
    }
}


enum WeightUnit: String, CaseIterable, Identifiable {
    case kg, lb
    var id: String { rawValue }
    var title: String {
        self == .kg ? String(localized: "كيلوغرام (kg)") : String(localized: "باوند (lb)")
    }
    func display(_ kg: Double) -> Double { self == .lb ? kg / 0.45359237 : kg }
    func canonical(_ value: Double) -> Double { self == .lb ? value * 0.45359237 : value }
    func formatted(_ kg: Double) -> String {
        "\(display(kg).formatted(.number.precision(.fractionLength(1)))) \(rawValue)"
    }
    func input(_ kg: Double) -> String {
        var text = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), display(kg))
        guard text.contains(".") else { return text }
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return text
    }
}
