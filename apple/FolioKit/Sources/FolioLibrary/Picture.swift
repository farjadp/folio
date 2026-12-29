import CoreGraphics
import Foundation
import ImageIO

/// Makes a picture small enough for a margin.
enum Picture {
    static let longest = 2048
    /// Above this a picture could use up the memory of the iPad while it is opened.
    static let mostPixels = 150_000_000

    /// Only the picture itself is written again, so place, camera and everything else that came with the file stay behind.
    static func reduce(_ data: Data) throws -> (Data, type: String, width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = facts[kCGImagePropertyPixelWidth] as? Int, let h = facts[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
        else { throw LibraryError.unsupported }
        guard w <= mostPixels / h else { throw LibraryError.tooLarge }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longest, max(w, h)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw LibraryError.corrupt }
        let isClear = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) && facts[kCGImagePropertyHasAlpha] as? Bool == true
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, (isClear ? "public.png" : "public.jpeg") as CFString, 1, nil) else { throw LibraryError.corrupt }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw LibraryError.corrupt }
        return (out as Data, isClear ? "image/png" : "image/jpeg", image.width, image.height)
    }
}
