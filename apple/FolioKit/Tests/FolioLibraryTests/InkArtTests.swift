import CoreGraphics
import ImageIO
import XCTest
@testable import FolioLibrary

final class InkArtTests: XCTestCase {
    private func png(paper: CGFloat, _ draw: (CGContext) -> Void) -> Data {
        let c = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(gray: paper, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        c.setFillColor(gray: 0, alpha: 1)
        draw(c)
        let out = NSMutableData()
        let target = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, c.makeImage()!, nil)
        CGImageDestinationFinalize(target)
        return out as Data
    }

    func testOnlyTheInkIsLeftAndItIsCutToItsLines() throws {
        // A model may answer with paper that is not quite white.
        let art = try inkArt(from: png(paper: 0.93) { c in
            c.fill(CGRect(x: 100, y: 50, width: 200, height: 8))
            c.fill(CGRect(x: 100, y: 50, width: 8, height: 150))
        })
        XCTAssertEqual(art.width, 200)
        XCTAssertEqual(art.height, 150)
        let bytes = [UInt8](try XCTUnwrap(art.dataProvider?.data as Data?))
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * art.width + x) * 4 + 3] }
        XCTAssertEqual(alpha(3, 75), 255, "the line is full ink")
        XCTAssertEqual(alpha(100, 20), 0, "the paper is clear")
    }

    func testAnEmptyPageADarkPictureAndNoPictureAreRefused() {
        XCTAssertThrowsError(try inkArt(from: png(paper: 1) { _ in }))
        XCTAssertThrowsError(try inkArt(from: png(paper: 0.1) { _ in }))
        XCTAssertThrowsError(try inkArt(from: Data("<html>".utf8)))
    }
}
