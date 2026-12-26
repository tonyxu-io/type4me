import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Gets a copied screenshot ready on this phone. A keyboard has little
/// memory, so the full picture is never decoded.
enum ScreenshotReader {
    static func prepare(_ picture: Data) async -> ReplyScreenshot? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { () -> ReplyScreenshot? in
                guard let image = scaled(picture), let jpeg = jpeg(of: image) else { return nil }
                return ReplyScreenshot(jpeg: jpeg, text: text(in: image))
            }
        }.value
    }

    /// Large enough for the text to stay readable, in a long one too.
    private static func scaled(_ picture: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0
        else { return nil }
        let longSide = min(4_000, max(1_600, 720 * max(width, height) / min(width, height)))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ] as CFDictionary)
    }

    private static func jpeg(of image: CGImage) -> Data? {
        let longSide = Double(max(image.width, image.height))
        for (quality, scale) in [(0.7, 1.0), (0.5, 1.0), (0.4, 0.7), (0.3, 0.5)] {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [
                kCGImageDestinationLossyCompressionQuality: quality,
                kCGImageDestinationImageMaxPixelSize: longSide * scale,
            ] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if data.length <= ReplyScreenshot.maxBytes { return data as Data }
        }
        return nil
    }

    private static func text(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
