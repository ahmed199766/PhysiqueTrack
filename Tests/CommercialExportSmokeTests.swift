import AVFoundation
import PDFKit
import UIKit
import XCTest
@testable import PhysiqueTrack

final class CommercialExportSmokeTests: XCTestCase {
    private let fm = FileManager.default

    private struct Fixtures {
        let folder: URL
        let shots: [CommercialShot]
    }

    private func fixtures() throws -> Fixtures {
        let folder = fm.temporaryDirectory.appendingPathComponent("FakeExportShots-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let samples = try [UIColor.systemTeal, UIColor.systemPurple].enumerated().map { pair -> CommercialShot in
                let (index, color) = pair
                let file = folder.appendingPathComponent("fixture-\(index).jpg")
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let canvas = CGSize(width: 96, height: 128)
                let art = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
                    context.cgContext.setFillColor(color.cgColor)
                    context.cgContext.fill(CGRect(origin: .zero, size: canvas))
                    context.cgContext.setFillColor(UIColor.white.cgColor)
                    context.cgContext.fill(CGRect(x: 24 + index * 18, y: 40, width: 22, height: 55))
                }
                try XCTUnwrap(art.jpegData(compressionQuality: 0.9)).write(to: file)
                return CommercialShot(date: "2026-12-\(10 + index)", weight: "7\(index) kg",
                                      measurements: ["Waist: 78 cm"], imageURL: file,
                                      photoDate: "2026-12-\(10 + index)")
            }
            return Fixtures(folder: folder, shots: samples)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    private func videoOptions() -> CommercialVideoOptions {
        CommercialVideoOptions(size: CommercialAspect.landscape.size(shortSide: 720), seconds: 0.34,
                               title: "Test progress", dates: true, weight: true,
                               measurements: true, blur: false)
    }

    func testVideoWritesPlayable720pMP4() async throws {
        let f = try fixtures()
        defer { try? fm.removeItem(at: f.folder) }
        let output = try await CommercialRenderer.video(shots: f.shots, options: videoOptions(), rtl: false) { _ in }
        defer { CommercialExportFiles.remove(output) }
        XCTAssertEqual(output.pathExtension, "mp4")

        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(size, CGSize(width: 1280, height: 720))
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(CMTimeGetSeconds(duration), 16.0 / 24.0, accuracy: 1.0 / 24.0)
        let generator = AVAssetImageGenerator(asset: asset)
        let first = try generator.copyCGImage(at: .zero, actualTime: nil)
        XCTAssertEqual(first.width, 1280)
        XCTAssertEqual(first.height, 720)
    }

    func testComparisonStoryDecodesAndLeavesInputUntouched() throws {
        let f = try fixtures()
        defer { try? fm.removeItem(at: f.folder) }
        let inputs = try f.shots.map { try Data(contentsOf: XCTUnwrap($0.imageURL)) }
        let options = CommercialImageOptions(layout: .story, background: .navy, spacing: 36, crop: true,
                                             horizontal: 0.4, vertical: -0.3, dates: true, weight: false, blur: false)
        let output = try CommercialRenderer.comparison(shots: f.shots, options: options, rtl: true)
        defer { CommercialExportFiles.remove(output) }
        let image = try XCTUnwrap(UIImage(contentsOfFile: output.path)?.cgImage)
        XCTAssertEqual(output.pathExtension, "jpg")
        XCTAssertEqual(image.width, 1080)
        XCTAssertEqual(image.height, 1920)
        XCTAssertEqual(try f.shots.map { try Data(contentsOf: XCTUnwrap($0.imageURL)) }, inputs)
        CommercialExportFiles.remove(output)
        XCTAssertFalse(fm.fileExists(atPath: output.path))
    }

    func testArabicRTLReportOpensInPDFKit() throws {
        let f = try fixtures()
        defer { try? fm.removeItem(at: f.folder) }
        let options = CommercialPDFOptions(dates: "١٠ – ١١ كانون الأول", name: "اسم تجريبي", photos: true,
                                          weight: true, blur: false, trend: [70, 71],
                                          changes: ["الخصر: ٧٨ ← ٧٩ سم"],
                                          notes: ["تمرين خفيف.\nملاحظة للتجربة فقط."], rtl: true)
        let output = try CommercialRenderer.report(shots: f.shots, options: options)
        defer { CommercialExportFiles.remove(output) }
        let doc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertGreaterThan(doc.pageCount, 0)
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).width, 595, accuracy: 1)
        XCTAssertEqual(page.bounds(for: .mediaBox).height, 842, accuracy: 1)
        XCTAssertTrue((page.string ?? "").contains("PHYSIQUETRACK"))
        // PDFKit may use Arabic presentation forms instead of base code points.
        XCTAssertTrue((doc.string ?? "").unicodeScalars.contains {
            (0x0600...0x06FF).contains(Int($0.value)) || (0xFB50...0xFEFF).contains(Int($0.value))
        })
    }

    func testUnreadableVideoPhotoLeavesNoPartialFile() async throws {
        let f = try fixtures()
        defer { try? fm.removeItem(at: f.folder) }
        let bad = CommercialShot(date: "2026-12-31", weight: "70 kg", measurements: [],
                                 imageURL: f.folder.appendingPathComponent("does-not-exist.jpg"), photoDate: nil)
        let exportFolder = fm.temporaryDirectory.appendingPathComponent("PhysiqueTrackExports", isDirectory: true)
        let before = Set((try? fm.contentsOfDirectory(atPath: exportFolder.path)) ?? [])
        do {
            let unexpected = try await CommercialRenderer.video(shots: [f.shots[0], bad], options: videoOptions(), rtl: false) { _ in }
            CommercialExportFiles.remove(unexpected)
            XCTFail("An unreadable input must not produce an export")
        } catch {
            XCTAssertEqual(error as? CommercialExportError, .data)
        }
        let after = Set((try? fm.contentsOfDirectory(atPath: exportFolder.path)) ?? [])
        XCTAssertTrue(after.subtracting(before).isEmpty, "An incomplete video must be removed")
    }
}
