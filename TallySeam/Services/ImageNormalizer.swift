import UIKit
import ImageIO

/// CGImage is immutable, so a normalized image can be handed between tasks.
struct NormalizedImage: @unchecked Sendable {
    let jpeg: Data
    let cgImage: CGImage
}

/// A decoded image passed from a background task to the UI. CGImage is immutable.
struct DecodedImage: @unchecked Sendable {
    let cgImage: CGImage
}

/// Re-renders an imported image upright, scaled to at most `maxDimension` pixels, and re-encodes it
/// as JPEG. Re-encoding drops all metadata (including GPS location) before anything is stored.
///
/// Images are decoded with ImageIO at the target size, never in full: the pixel size is read from
/// the file header first, and an image claiming more than `maximumSourcePixels` is refused, so a
/// small crafted file can't make the app decode gigabytes.
enum ImageNormalizer {
    /// Above any phone camera (48 MP) and far below what a crafted header can claim.
    static let maximumSourcePixels = 120_000_000
    /// For formats ImageIO generally decodes in full before scaling (PNG, GIF, TIFF and others),
    /// a lower limit keeps that full decode to about 200 MB.
    static let maximumFullDecodePixels = 50_000_000
    /// Formats ImageIO can decode at a reduced size, so `maximumSourcePixels` applies.
    private static let subsamplingTypes: Set<String> = ["public.jpeg", "public.heic", "public.heif"]

    static func normalize(_ data: Data, maxDimension: CGFloat = 2400, quality: CGFloat = 0.82) -> NormalizedImage? {
        guard maxDimension.isFinite, maxDimension >= 1, maxDimension <= 100_000, let source = imageSource(data),
              let image = downsampled(source, maxPixel: Int(maxDimension)) else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: quality), let cg = rendered.cgImage else { return nil }
        return NormalizedImage(jpeg: jpeg, cgImage: cg)
    }

    /// An upright image no larger than `maxPixel` on its longest side, for thumbnails. Decoded at that
    /// size rather than in full.
    static func thumbnail(_ data: Data, maxPixel: Int) -> CGImage? {
        guard maxPixel >= 1, let source = imageSource(data) else { return nil }
        return downsampled(source, maxPixel: maxPixel)
    }

    /// The image source, or nil when the data isn't an image or claims too many pixels. Only the
    /// header is read here. Internal so tests can check the size limit directly.
    static func imageSource(_ data: Data) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        let type = CGImageSourceGetType(source) as String? ?? ""
        let limit = subsamplingTypes.contains(type) ? maximumSourcePixels : maximumFullDecodePixels
        guard !overflow, pixels <= limit else { return nil }
        return source
    }

    /// Decodes the first image scaled down to `maxPixel` on its longest side (never scaled up),
    /// with the EXIF orientation applied so it is upright.
    private static func downsampled(_ source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as [CFString: Any] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
