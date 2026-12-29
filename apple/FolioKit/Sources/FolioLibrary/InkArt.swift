import CoreGraphics
import Foundation
import ImageIO

public enum InkArtError: Error { case unreadable, notADrawing }

/// Turns a picture of black lines on white into ink alone: black where the pen went, clear elsewhere, cut to its lines.
/// The paper and the color of the ink are then Folio's own, whatever white the model made.
public func inkArt(from data: Data, longestSide: Int = 1200) throws -> CGImage {
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longestSide]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw InkArtError.unreadable }
    let w = image.width, h = image.height
    var gray = [UInt8](repeating: 255, count: w * h)
    let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard drawn else { throw InkArtError.unreadable }

    // Lighter than 205 is paper, darker than 65 is full ink, and between them lie the soft edges of a line.
    let ink = gray.map { UInt8(max(0, min(255, (205 - Int($0)) * 255 / 140))) }
    var rows = [Int](repeating: 0, count: h), columns = [Int](repeating: 0, count: w)
    for y in 0 ..< h { for x in 0 ..< w where ink[y * w + x] > 60 { rows[y] += 1; columns[x] += 1 } }
    let share = Double(rows.reduce(0, +)) / Double(w * h)
    // An empty page, or a dark photograph.
    guard share > 0.002, share < 0.5,
          let top = rows.firstIndex(where: { $0 > 1 }), let bottom = rows.lastIndex(where: { $0 > 1 }),
          let left = columns.firstIndex(where: { $0 > 1 }), let right = columns.lastIndex(where: { $0 > 1 }), bottom > top, right > left
    else { throw InkArtError.notADrawing }

    let width = right - left + 1, height = bottom - top + 1
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0 ..< height { for x in 0 ..< width { pixels[(y * width + x) * 4 + 3] = ink[(y + top) * w + x + left] } }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let out = CGImage(
              width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
          )
    else { throw InkArtError.unreadable }
    return out
}
