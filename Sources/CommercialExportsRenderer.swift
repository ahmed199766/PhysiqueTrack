import AVFoundation
import CoreImage
import ImageIO
import UIKit
import Vision

enum CommercialText {
    static func get(_ key: String) -> String {
        NSLocalizedString(key, tableName: "CommercialExports", bundle: .main, value: key, comment: "")
    }
}

enum CommercialExportError: Error, Equatable { case data, face, render, timeout }

enum CommercialExportFormat: String, CaseIterable, Identifiable {
    case video, comparison, report
    var id: Self { self }
    var title: String { CommercialText.get(rawValue) }
    var fileExtension: String {
        switch self { case .video: return "mp4"; case .comparison: return "jpg"; case .report: return "pdf" }
    }
}

enum CommercialAspect: String, CaseIterable, Identifiable {
    case portrait, landscape, square
    var id: Self { self }
    func size(shortSide: Int) -> CGSize {
        let longSide = shortSide * 16 / 9
        switch self {
        case .portrait: return CGSize(width: shortSide, height: longSide)
        case .landscape: return CGSize(width: longSide, height: shortSide)
        case .square: return CGSize(width: shortSide, height: shortSide)
        }
    }
}

enum CommercialLayout: String, CaseIterable, Identifiable {
    case sideBySide, vertical, cards, minimal, story, square
    var id: Self { self }
    var title: String { CommercialText.get(rawValue) }
}

enum CommercialBackground: String, CaseIterable, Identifiable {
    case graphite, cream, navy
    var id: Self { self }
    var color: UIColor {
        switch self {
        case .graphite: return UIColor(red: 0.10, green: 0.12, blue: 0.15, alpha: 1)
        case .cream: return UIColor(red: 0.97, green: 0.94, blue: 0.87, alpha: 1)
        case .navy: return UIColor(red: 0.10, green: 0.17, blue: 0.32, alpha: 1)
        }
    }
    var foreground: UIColor { self == .cream ? .black : .white }
}

struct CommercialShot {
    let date: String
    let weight: String
    let measurements: [String]
    let imageURL: URL?
    let photoDate: String?
}

struct CommercialVideoOptions {
    let size: CGSize
    let seconds: Double
    let title: String
    let dates: Bool
    let weight: Bool
    let measurements: Bool
    let blur: Bool
}

struct CommercialImageOptions {
    let layout: CommercialLayout
    let background: CommercialBackground
    let spacing: CGFloat
    let crop: Bool
    let horizontal: CGFloat
    let vertical: CGFloat
    let dates: Bool
    let weight: Bool
    let blur: Bool
}

struct CommercialPDFOptions {
    let dates: String
    let name: String
    let photos: Bool
    let weight: Bool
    let blur: Bool
    let trend: [Double]
    let changes: [String]
    let notes: [String]
    let rtl: Bool
}

enum CommercialExportFiles {
    private static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PhysiqueTrackExports", isDirectory: true)
    }
    static func make(_ format: CommercialExportFormat) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url.appendingPathComponent("PhysiqueTrack-\(UUID().uuidString).\(format.fileExtension)")
    }
    static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
    static func remove(_ url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
    static func removeStale() {
        let oldest = Date().addingTimeInterval(-24 * 3600)
        let key = URLResourceKey.contentModificationDateKey
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key])) ?? []
        for url in urls where url.lastPathComponent.hasPrefix("PhysiqueTrack-") {
            if let modified = (try? url.resourceValues(forKeys: [key]))?.contentModificationDate, modified < oldest {
                remove(url)
            }
        }
    }
}

enum CommercialRenderer {
    /// Decode and transform copies only. If detection fails, do not export a potentially identifiable image.
    static func photo(_ url: URL?, blur: Bool) throws -> UIImage {
        guard let url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { throw CommercialExportError.data }
        guard blur else { return UIImage(cgImage: cg) }
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        guard let faces = request.results, !faces.isEmpty else { throw CommercialExportError.face }
        let original = CIImage(cgImage: cg)
        let pixelated = original.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 34])
        let covered = faces.reduce(original) { frame, observation in
            let r = VNImageRectForNormalizedRect(observation.boundingBox, cg.width, cg.height)
            let area = r.insetBy(dx: -r.width * 0.28, dy: -r.height * 0.28).intersection(original.extent)
            return pixelated.cropped(to: area).composited(over: frame)
        }
        guard let result = CIContext().createCGImage(covered, from: original.extent) else { throw CommercialExportError.render }
        return UIImage(cgImage: result)
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return f
    }

    private static func draw(_ photo: UIImage, in frame: CGRect, context: CGContext,
                             crop: Bool = false, x: CGFloat = 0, y: CGFloat = 0) {
        let factors = (frame.width / photo.size.width, frame.height / photo.size.height)
        let scale = crop ? max(factors.0, factors.1) : min(factors.0, factors.1)
        let w = photo.size.width * scale
        let h = photo.size.height * scale
        let extraX = max(0, w - frame.width) / 2
        let extraY = max(0, h - frame.height) / 2
        context.saveGState()
        context.clip(to: frame)
        photo.draw(in: CGRect(x: frame.midX - w / 2 + x * extraX,
                              y: frame.midY - h / 2 + y * extraY, width: w, height: h))
        context.restoreGState()
    }

    private static func label(_ text: String, in frame: CGRect, font: UIFont, color: UIColor,
                              alignment: NSTextAlignment = .center, rtl: Bool = false, singleLine: Bool = true) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.baseWritingDirection = rtl ? .rightToLeft : .natural
        style.lineBreakMode = singleLine ? .byTruncatingTail : .byWordWrapping
        (text as NSString).draw(with: frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                               attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style], context: nil)
    }

    static func comparison(shots: [CommercialShot], options: CommercialImageOptions, rtl: Bool, alignSide: Bool = false) throws -> URL {
        guard shots.count == 2 else { throw CommercialExportError.data }
        var flipAfter = false
        if alignSide, let a = shots[0].imageURL, let b = shots[1].imageURL, a != b,
           let first = UIImage(contentsOfFile: a.path).flatMap(SidePhotoAlignment.Frame.init),
           let last = UIImage(contentsOfFile: b.path).flatMap(SidePhotoAlignment.Frame.init) {
            flipAfter = SidePhotoAlignment.shouldFlip(before: first, after: last)
        }
        try Task.checkCancellation()
        let photos = try shots.map { try photo($0.imageURL, blur: options.blur) }
        let stacked = options.layout == .story || options.layout == .vertical
        let size: CGSize
        switch options.layout {
        case .story: size = CGSize(width: 1080, height: 1920)
        case .square: size = CGSize(width: 1080, height: 1080)
        case .vertical: size = CGSize(width: 1080, height: 1500)
        case .cards: size = CGSize(width: 1200, height: 1040)
        default: size = CGSize(width: 1200, height: 860)
        }
        let width = size.width, height = size.height
        let inset: CGFloat = options.layout == .minimal ? 20 : 50
        let gap = options.spacing
        let top: CGFloat = options.layout == .minimal ? 20 : 124
        let bottom: CGFloat = options.layout == .minimal ? 28 : 50
        let color = options.background.foreground
        let image = UIGraphicsImageRenderer(size: size, format: format()).image { drawContext in
            let g = drawContext.cgContext
            g.setFillColor(options.background.color.cgColor)
            g.fill(CGRect(origin: .zero, size: size))
            if options.layout != .minimal {
                label(CommercialText.get("comparison"), in: CGRect(x: inset, y: 38, width: width - inset * 2, height: 62),
                      font: .systemFont(ofSize: 49, weight: .semibold), color: color, rtl: rtl)
            }
            for i in shots.indices {
                let column = rtl && !stacked ? 1 - i : i
                let cellW = stacked ? width - 2 * inset : (width - 2 * inset - gap) / 2
                let cellH = stacked ? (height - top - bottom - gap) / 2 : height - top - bottom
                let cell = CGRect(x: inset + (stacked ? 0 : CGFloat(column) * (cellW + gap)),
                                  y: top + (stacked ? CGFloat(i) * (cellH + gap) : 0), width: cellW, height: cellH)
                let card = options.layout == .cards
                if card {
                    g.setFillColor(color.withAlphaComponent(0.12).cgColor)
                    g.addPath(UIBezierPath(roundedRect: cell, cornerRadius: 34).cgPath)
                    g.fillPath()
                }
                let margin: CGFloat = card ? 20 : 0
                let foot: CGFloat = options.dates || options.weight ? 100 : 65
                let imageFrame = CGRect(x: cell.minX + margin, y: cell.minY + margin,
                                        width: cellW - 2 * margin, height: cellH - foot - margin)
                g.saveGState()
                if i == 1 && flipAfter {
                    g.translateBy(x: 2 * imageFrame.midX, y: 0)
                    g.scaleBy(x: -1, y: 1)
                }
                draw(photos[i], in: imageFrame, context: g, crop: options.crop,
                     x: options.horizontal, y: options.vertical)
                g.restoreGState()
                label(CommercialText.get(i == 0 ? "before" : "after"),
                      in: CGRect(x: cell.minX + 8, y: imageFrame.maxY + 10, width: cellW - 16, height: 42),
                      font: .boldSystemFont(ofSize: 34), color: color, rtl: rtl)
                let shot = shots[i]
                let detail = [options.dates ? shot.date : "", options.weight ? shot.weight : ""]
                    .filter { !$0.isEmpty }.joined(separator: "  •  ")
                label(detail, in: CGRect(x: cell.minX + 8, y: imageFrame.maxY + 53, width: cellW - 16, height: 40),
                      font: .systemFont(ofSize: 27), color: color, rtl: rtl)
            }
        }
        guard let data = image.jpegData(compressionQuality: 0.93) else { throw CommercialExportError.render }
        return try write(data, format: .comparison)
    }

    private static func write(_ data: Data, format: CommercialExportFormat) throws -> URL {
        let url = try CommercialExportFiles.make(format)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            CommercialExportFiles.remove(url)
            throw error
        }
    }

    static func report(shots: [CommercialShot], options: CommercialPDFOptions) throws -> URL {
        guard shots.count == 2 else { throw CommercialExportError.data }
        let photos: [UIImage?] = try options.photos ? shots.map { shot in
            guard let url = shot.imageURL else { return nil }
            return try photo(url, blur: options.blur)
        } : [nil, nil]
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { pdf in
            let ink = UIColor(red: 0.06, green: 0.15, blue: 0.24, alpha: 1)
            let teal = UIColor(red: 0.05, green: 0.42, blue: 0.43, alpha: 1)
            let muted = UIColor(red: 0.27, green: 0.36, blue: 0.40, alpha: 1)
            var y: CGFloat = 0
            let alignment: NSTextAlignment = options.rtl ? .right : .left
            func text(_ string: String, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = .black) {
                label(string, in: CGRect(x: 44, y: y, width: 507, height: size + 12),
                      font: .systemFont(ofSize: size, weight: weight), color: color, alignment: alignment, rtl: options.rtl)
                y += size + 11
            }
            func begin() {
                pdf.beginPage()
                pdf.cgContext.setFillColor(UIColor.white.cgColor)
                pdf.cgContext.fill(page)
                pdf.cgContext.setFillColor(teal.cgColor)
                pdf.cgContext.fill(CGRect(x: 0, y: 0, width: 595, height: 10))
                y = 37
                text("PHYSIQUETRACK", size: 12, weight: .semibold, color: teal)
                text(CommercialText.get("report"), size: 29, weight: .bold, color: ink)
                text(options.dates, size: 14, color: muted)
            }
            func room(_ height: CGFloat) {
                if y + height > 805 { begin(); y += 8 }
            }
            begin()
            if !options.name.isEmpty { text(options.name, size: 16, weight: .medium, color: ink) }
            y += 16
            let columns: [String] = ["before", "after"]
            for i in 0..<2 {
                let position = options.rtl ? 1 - i : i
                let frame = CGRect(x: 44 + CGFloat(position) * 258, y: y, width: 249, height: 40)
                label(CommercialText.get(columns[i]), in: frame, font: .boldSystemFont(ofSize: 15), color: teal, rtl: options.rtl)
                let shot = shots[i]
                label([shot.date, options.weight ? shot.weight : ""].filter { !$0.isEmpty }.joined(separator: "  •  "),
                      in: frame.offsetBy(dx: 0, dy: 21), font: .systemFont(ofSize: 12), color: ink, rtl: options.rtl)
                if let picture = photos[i] {
                    draw(picture, in: CGRect(x: frame.minX, y: y + 47, width: frame.width, height: 200), context: pdf.cgContext)
                    if let photoDate = shot.photoDate {
                        label(photoDate, in: CGRect(x: frame.minX, y: y + 251, width: frame.width, height: 19),
                              font: .systemFont(ofSize: 10), color: muted, rtl: options.rtl)
                    }
                }
            }
            y += photos.contains(where: { $0 != nil }) ? 280 : 64
            if options.trend.count > 1 {
                room(130)
                text(CommercialText.get("trend"), size: 18, weight: .semibold, color: ink)
                let g = pdf.cgContext
                let chart = CGRect(x: 47, y: y + 5, width: 501, height: 77)
                g.setFillColor(teal.withAlphaComponent(0.08).cgColor)
                g.fill(chart)
                let low = options.trend.min() ?? 0, high = options.trend.max() ?? 0
                let points = options.trend.enumerated().map { index, value -> CGPoint in
                    let x = CGFloat(index) / CGFloat(options.trend.count - 1)
                    let normalized = high == low ? 0.5 : (value - low) / (high - low)
                    return CGPoint(x: chart.minX + 6 + (chart.width - 12) * (options.rtl ? 1 - x : x),
                                   y: chart.maxY - 6 - CGFloat(normalized) * (chart.height - 12))
                }
                g.setStrokeColor(teal.cgColor); g.setLineWidth(2.4)
                if let first = points.first {
                    g.beginPath(); g.move(to: first)
                    for p in points.dropFirst() { g.addLine(to: p) }
                    g.strokePath()
                }
                y += 105
            }
            if !options.changes.isEmpty {
                room(62)
                text(CommercialText.get("changes"), size: 18, weight: .semibold, color: ink)
                for line in options.changes {
                    room(26)
                    text(line, size: 13, color: muted)
                }
                y += 10
            }
            if !options.notes.isEmpty {
                room(70)
                text(CommercialText.get("notes"), size: 18, weight: .semibold, color: ink)
                for line in options.notes {
                    // Fit the longest readable prefix and continue on the next page without dropping notes.
                    let font = UIFont.systemFont(ofSize: 13)
                    let style = NSMutableParagraphStyle()
                    style.alignment = alignment
                    style.baseWritingDirection = options.rtl ? .rightToLeft : .natural
                    style.lineBreakMode = .byWordWrapping
                    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: style]
                    let flags: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                    for content in line.split(separator: "\n", omittingEmptySubsequences: false) {
                        var rest = content[content.startIndex...]
                        if rest.isEmpty { room(16); y += 16; continue }
                        while !rest.isEmpty {
                            room(34)
                            let space = 805 - y
                            func height(_ prefix: String) -> CGFloat {
                                ceil((prefix as NSString).boundingRect(with: CGSize(width: 507, height: 100_000),
                                                                      options: flags, attributes: attributes, context: nil).height) + 2
                            }
                            var low = 1
                            var high = min(rest.count, 4000)
                            while low < high {
                                let mid = (low + high + 1) / 2
                                if height(String(rest.prefix(mid))) <= space { low = mid } else { high = mid - 1 }
                            }
                            var fit = low
                            if fit < rest.count {
                                let prefix = String(rest.prefix(fit))
                                if let split = prefix.lastIndex(where: { $0.isWhitespace }), split != prefix.startIndex {
                                    fit = prefix.distance(from: prefix.startIndex, to: split) + 1
                                }
                            }
                            let fragment = String(rest.prefix(fit))
                            let h = height(fragment)
                            (fragment as NSString).draw(with: CGRect(x: 44, y: y, width: 507, height: h),
                                                        options: flags, attributes: attributes, context: nil)
                            rest = rest.dropFirst(fit)
                            y += h + 3
                        }
                    }
                    y += 8
                }
            }
        }
        return try write(pdf, format: .report)
    }

    static func video(shots: [CommercialShot], options: CommercialVideoOptions, rtl: Bool,
                      progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        guard shots.count >= 2 else { throw CommercialExportError.data }
        let url = try CommercialExportFiles.make(.video)
        var committed = false
        defer { if !committed { CommercialExportFiles.remove(url) } }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let width = Int(options.size.width), height = Int(options.size.height)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        defer { if !committed, writer.status == .writing { writer.cancelWriting() } }
        guard writer.canAdd(input) else { throw CommercialExportError.render }
        writer.add(input)
        guard writer.startWriting() else { throw CommercialExportError.render }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw CommercialExportError.render }
        let ci = CIContext()
        let bounds = CGRect(origin: .zero, size: options.size)
        let fps: Int32 = 24
        let count = max(8, Int(options.seconds * Double(fps)))
        let fade = max(4, count / 3)
        let total = shots.count * count
        var last: CIImage?
        var index = 0

        for shot in shots {
            try Task.checkCancellation()
            let current: CIImage = try autoreleasepool {
                let picture = try photo(shot.imageURL, blur: options.blur)
                let image = UIGraphicsImageRenderer(size: options.size, format: format()).image { ctx in
                    let g = ctx.cgContext
                    g.setFillColor(UIColor.black.cgColor); g.fill(bounds)
                    draw(picture, in: bounds, context: g)
                    let inset = options.size.width * 0.06
                    let unit = min(options.size.width, options.size.height) / 24
                    if !options.title.isEmpty {
                        let banner = CGRect(x: inset, y: inset / 2, width: bounds.width - 2 * inset, height: unit * 2)
                        g.setFillColor(UIColor.black.withAlphaComponent(0.63).cgColor); g.fill(banner)
                        label(options.title, in: banner.insetBy(dx: 6, dy: unit * 0.26), font: .boldSystemFont(ofSize: unit),
                              color: .white, rtl: rtl)
                    }
                    let line = [options.dates ? shot.date : "", options.weight ? shot.weight : ""]
                        .filter { !$0.isEmpty }.joined(separator: "  •  ")
                    let detail = options.measurements ? shot.measurements.joined(separator: "  •  ") : ""
                    let captions = [line] + (detail.isEmpty ? [] : shot.measurements)
                    let rows = captions.filter { !$0.isEmpty }
                    if !rows.isEmpty {
                        let step = unit * 0.98
                        let h = CGFloat(rows.count) * step + unit * 0.45
                        let frame = CGRect(x: inset, y: bounds.height - inset / 2 - h, width: bounds.width - 2 * inset, height: h)
                        g.setFillColor(UIColor.black.withAlphaComponent(0.78).cgColor); g.fill(frame)
                        for (i, row) in rows.enumerated() {
                            label(row, in: CGRect(x: frame.minX + 5, y: frame.minY + unit * 0.15 + CGFloat(i) * step,
                                                  width: frame.width - 10, height: step),
                                  font: .systemFont(ofSize: unit * 0.73, weight: .semibold), color: .white, rtl: rtl)
                        }
                    }
                }
                guard let cg = image.cgImage else { throw CommercialExportError.render }
                return CIImage(cgImage: cg)
            }
            for frameIndex in 0..<count {
                let start = ContinuousClock.now
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw CommercialExportError.render }
                    guard start.duration(to: .now) < .seconds(20) else { throw CommercialExportError.timeout }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                try Task.checkCancellation()
                try autoreleasepool {
                    let frame: CIImage
                    if let last, frameIndex < fade {
                        let alpha = Double(frameIndex + 1) / Double(fade + 1)
                        frame = last.applyingFilter("CIDissolveTransition",
                                                   parameters: [kCIInputTargetImageKey: current, kCIInputTimeKey: alpha])
                    } else { frame = current }
                    var buf: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf) == kCVReturnSuccess, let buf else {
                        throw CommercialExportError.render
                    }
                    ci.render(frame, to: buf, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
                    guard adaptor.append(buf, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
                        throw CommercialExportError.render
                    }
                }
                index += 1
                if index % max(1, total / 50) == 0 { await progress(Double(index) / Double(total)) }
            }
            last = current
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(index), timescale: fps))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw CommercialExportError.render }
        try CommercialExportFiles.protect(url)
        committed = true
        return url
    }
}
