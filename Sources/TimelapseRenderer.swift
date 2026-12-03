import AVFoundation
import CoreImage
import ImageIO
import Vision

enum TimelapseError: LocalizedError {
    case proRequired, tooFewPhotos, unreadablePhoto, faceNotFound, renderFailed

    var errorDescription: String? {
        switch self {
        case .proRequired: return String(localized: "تصدير الفيديو يحتاج PhysiqueTrack Pro.")
        case .tooFewPhotos: return String(localized: "أضف صورتين على الأقل من نفس الزاوية.")
        case .unreadablePhoto: return String(localized: "تعذّرت قراءة إحدى الصور.")
        case .faceNotFound: return String(localized: "ما قدرنا نحدد الوجه بإحدى الصور. غيّر الزاوية أو صدّر بدون طمس إذا يناسبك.")
        case .renderFailed: return String(localized: "تعذّر إنشاء الفيديو. حاول مرة ثانية.")
        }
    }
}

enum TimelapseRenderer {
    static func render(photos: [URL], blurFaces: Bool, secondsPerPhoto: Double = 0.5) async throws -> URL {
        guard photos.count >= 2 else { throw TimelapseError.tooFewPhotos }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhysiqueTrack-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let width = 720
        let height = 960
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        let writerFrames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        var finished = false
        defer {
            if !finished {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: output)
            }
        }
        guard writer.canAdd(input) else { throw TimelapseError.renderFailed }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TimelapseError.renderFailed }
        writer.startSession(atSourceTime: .zero)
        guard let pool = writerFrames.pixelBufferPool else { throw TimelapseError.renderFailed }
        let context = CIContext()
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        var index: Int64 = 0

        for url in photos {
            try Task.checkCancellation()
            let buffer = try autoreleasepool {
                try makeFrame(url: url, blurFaces: blurFaces, context: context, bounds: bounds, pool: pool)
            }
            // Display each photo at 24 frames per second.
            let frameCount = Int(min(2, max(0.5, secondsPerPhoto)) * 24)
            for _ in 0..<frameCount {
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? TimelapseError.renderFailed }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                try Task.checkCancellation()
                guard writerFrames.append(buffer, withPresentationTime: CMTime(value: index, timescale: 24)) else {
                    throw writer.error ?? TimelapseError.renderFailed
                }
                index += 1
            }
        }
        writer.endSession(atSourceTime: CMTime(value: index, timescale: 24))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? TimelapseError.renderFailed }
        finished = true
        return output
    }

    private static func makeFrame(url: URL, blurFaces: Bool, context: CIContext, bounds: CGRect, pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280
              ] as CFDictionary) else { throw TimelapseError.unreadablePhoto }
        var photo = CIImage(cgImage: decoded)
        if blurFaces {
            let request = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cgImage: decoded, options: [:]).perform([request])
            guard let faces = request.results, !faces.isEmpty else { throw TimelapseError.faceNotFound }
            let extent = photo.extent
            let pixelated = photo.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 38])
            for face in faces {
                let rect = VNImageRectForNormalizedRect(face.boundingBox, decoded.width, decoded.height)
                let area = rect.insetBy(dx: -rect.width * 0.28, dy: -rect.height * 0.28).intersection(extent)
                photo = pixelated.cropped(to: area).composited(over: photo)
            }
        }
        let scale = min(bounds.width / photo.extent.width, bounds.height / photo.extent.height)
        let scaled = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let fitted = scaled.transformed(by: CGAffineTransform(
            translationX: (bounds.width - scaled.extent.width) / 2,
            y: (bounds.height - scaled.extent.height) / 2
        ))
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { throw TimelapseError.renderFailed }
        let frame = fitted.composited(over: CIImage(color: .black).cropped(to: bounds))
        context.render(frame, to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }
}
