@testable import FolioCore
import XCTest

final class PageCurlTests: XCTestCase {
    private let page = PageCurl(width: 450, height: 640)

    func testTheEdgeStaysUnderTheFinger() {
        for edge in stride(from: -449.0, through: 449, by: 7) {
            XCTAssertEqual(page.edge(fold: page.fold(edge: edge)), edge, accuracy: 0.01)
        }
    }

    func testStartsFlatAndEndsFlatOnTheOtherSide() {
        for (x, y) in [(0.0, 0.0), (200, 300), (450, 640)] {
            let start = page.place(x: x, y: y, fold: page.fold(edge: 450), slant: 0, grab: 500)
            XCTAssertEqual(start.x, x, accuracy: 0.01)
            XCTAssertEqual(start.z, 0, accuracy: 0.01)
            let end = page.place(x: x, y: y, fold: page.fold(edge: -450), slant: page.slant(0.5, fold: 0, grab: 500), grab: 500)
            XCTAssertEqual(end.x, -x, accuracy: 1)
            XCTAssertEqual(end.y, y, accuracy: 1)
            XCTAssertLessThan(end.z, 1)
        }
    }

    func testThePageNeverLeavesTheHinge() {
        for edge in stride(from: -450.0, through: 450, by: 25) {
            for grab in [0.0, 100, 320, 640] {
                for wanted in [-3.0, -0.4, 0, 0.4, 3] {
                    let fold = page.fold(edge: edge), slant = page.slant(wanted, fold: fold, grab: grab)
                    for y in stride(from: 0.0, through: 640, by: 64) {
                        let p = page.place(x: 0, y: y, fold: fold, slant: slant, grab: grab)
                        XCTAssertEqual(p.x, 0, accuracy: 0.001)
                        XCTAssertEqual(p.y, y, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testPaperDoesNotStretch() {
        let fold = page.fold(edge: 40), slant = page.slant(0.4, fold: fold, grab: 500)
        for x in stride(from: 0.0, to: 450, by: 2) {
            let a = page.place(x: x, y: 400, fold: fold, slant: slant, grab: 500), b = page.place(x: x + 2, y: 400, fold: fold, slant: slant, grab: 500)
            let length = (pow(b.x - a.x, 2) + pow(b.y - a.y, 2) + pow(b.z - a.z, 2)).squareRoot()
            XCTAssertEqual(length, 2, accuracy: 0.02)
        }
    }

    func testTheGlideEndsInPlaceAndNeverPassesIt() {
        for speed in [-4000.0, -300, 0, 900, 9000] {
            let glide = Glide(from: 100, to: -450, speed: speed, seconds: 0.5)
            XCTAssertEqual(glide.value(at: 0), 100, accuracy: 0.001)
            XCTAssertEqual(glide.value(at: 0.5), -450, accuracy: 0.001)
            XCTAssertEqual(glide.value(at: 9), -450, accuracy: 0.001)
            var last = 100.0
            for t in stride(from: 0.0, through: 0.5, by: 0.01) {
                let now = glide.value(at: t)
                XCTAssertLessThanOrEqual(now, last + 0.001)
                last = now
            }
        }
    }

    func testTheSoundFollowsTheTurn() {
        let rate = 44100.0
        let (left, right) = PaperSound.turn(seconds: 0.6, rate: rate, seed: 7, leftward: true)
        XCTAssertEqual(left.count, right.count)
        XCTAssertLessThanOrEqual(max(left.map(abs).max()!, right.map(abs).max()!), 0.8)
        func energy(_ s: [Float], _ from: Double, _ to: Double) -> Float { s[Int(from * rate) ..< Int(to * rate)].reduce(0) { $0 + $1 * $1 } }
        XCTAssertGreaterThan(energy(right, 0, 0.2), energy(left, 0, 0.2) * 1.5, "starts on the right")
        XCTAssertGreaterThan(energy(left, 0.4, 0.6), energy(right, 0.4, 0.6) * 1.5, "ends on the left")
        XCTAssertGreaterThan(energy(left, 0.6, 0.65), energy(left, 0.75, 0.8) * 20, "lands, then dies away")
        XCTAssertEqual(left.last!, 0, accuracy: 0.001)
        XCTAssertNotEqual(left, PaperSound.turn(seconds: 0.6, rate: rate, seed: 8, leftward: true).left, "no two pages sound the same")
    }

    func testAPageIsLoudEnoughAndNeverDistorted() {
        let rate = 48000.0
        /// The loudest 50 ms of one page, both sides together, in dBFS.
        func loudest(_ s: (left: [Float], right: [Float]), level: Float) -> Float {
            let power = zip(s.left, s.right).map { ($0 * $0 + $1 * $1) * level * level }
            return stride(from: 0, to: power.count - 2400, by: 600).map { 10 * log10(power[$0 ..< $0 + 2400].reduce(0, +) / 2400) }.max()!
        }
        for seconds in [0.12, 0.3, 0.6, 1] {
            let pages = (1 ... 12 as ClosedRange<UInt64>).map { PaperSound.turn(seconds: seconds, rate: rate, seed: $0 * 7919, leftward: true) }
            // 0.4 is where the slider starts.
            let normal = pages.map { loudest($0, level: Float(PaperSound.level(volume: 0.4))) }.sorted()
            XCTAssertGreaterThan(normal[6], -24, "\(seconds) s")
            XCTAssertLessThan(normal[6], -10, "\(seconds) s")
            // A second page right after the first, at full volume.
            let full = Float(PaperSound.level(volume: 1)), late = 4800
            for (a, b) in zip(pages, pages.dropFirst()) {
                XCTAssertLessThan((late ..< a.left.count).map { abs(a.left[$0] + b.left[$0 - late]) * full }.max()!, 1)
            }
        }
        XCTAssertEqual(PaperSound.level(volume: 0), 0)
        XCTAssertGreaterThan(PaperSound.level(volume: 0.05), 0.15, "the lowest place can still be heard")
    }
}
