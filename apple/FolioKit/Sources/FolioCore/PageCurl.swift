import Foundation

/// The shape of one sheet of paper while it turns. The hinge is at x = 0 and the free edge starts at x = `width`; y runs down.
/// Paper before the fold line lies flat. After it, the paper rolls over a cylinder and lies upside down on the other side.
/// `PageTurn.metal` in the app draws the same shape.
public struct PageCurl: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// The roll gets tighter near the hinge, so the sheet comes to lie flat.
    public func radius(fold: Double) -> Double {
        max(0.15 * width * pow(min(max(fold / width, 0), 1), 0.6), width * 0.0005)
    }

    /// Where the free edge is seen when the paper folds at `fold`. Runs from `width` (closed) to `-width` (turned).
    public func edge(fold: Double) -> Double {
        let r = radius(fold: fold), past = width - fold
        return past < .pi * r ? fold + r * sin(past / r) : 2 * fold - width + .pi * r
    }

    /// The fold that brings the free edge to `edge`, so the paper stays under the finger.
    public func fold(edge: Double) -> Double {
        if edge >= width { return width }
        if edge <= -width { return 0 }
        var low = 0.0, high = width
        for _ in 0 ..< 40 {
            let mid = (low + high) / 2
            if self.edge(fold: mid) < edge { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    /// A slanted fold lifts a corner first. It may never reach the hinge, or the page would tear out of the book.
    public func slant(_ wanted: Double, fold: Double, grab: Double) -> Double {
        let most = min(0.9 * max(fold, 0) / max(grab, height - grab, 1), 0.7)
        return min(max(wanted, -most), most)
    }

    /// Where a point of the sheet is now. `z` is the height above the book.
    public func place(x: Double, y: Double, fold: Double, slant: Double, grab: Double) -> (x: Double, y: Double, z: Double) {
        let n = 1 / (1 + slant * slant).squareRoot(), m = slant * n
        let r = radius(fold: fold)
        let s = (x - fold) * n + (y - grab) * m
        guard s > 0 else { return (x, y, 0) }
        let t = s < .pi * r ? r * sin(s / r) : .pi * r - s
        return (x + (t - s) * n, y + (t - s) * m, s < .pi * r ? r * (1 - cos(s / r)) : 2 * r)
    }
}

/// The way from where the finger let go to the end of the turn. It keeps the finger's speed and still moves a little when the paper lands.
public struct Glide: Equatable, Sendable {
    public let from, to, seconds: Double
    private let start, end: Double

    public init(from: Double, to: Double, speed: Double, seconds: Double, landing: Double = 0.7) {
        self.from = from
        self.to = to
        self.seconds = max(seconds, 0.01)
        let way = to - from
        // A speed that would shoot past the end, or run backwards, is held back.
        start = way == 0 ? 0 : min(max(speed * self.seconds / way, 0), 2.2) * way
        end = landing * way
    }

    public func value(at time: Double) -> Double {
        let t = min(max(time / seconds, 0), 1), u = 1 - t
        return from * (1 + 2 * t) * u * u + start * t * u * u + to * t * t * (3 - 2 * t) - end * t * t * u
    }
}

/// The sound of a page, made by calculation. Air and rustle while it moves, small crackles as it bends, a soft pat when it lands.
public enum PaperSound {
    /// - Parameters:
    ///   - seconds: how long the paper moves. It lands at that moment, and the sound dies away after it.
    ///   - seed: another number gives another page, so no two turns sound the same.
    ///   - leftward: the paper moves from right to left, and the sound with it.
    public static func turn(seconds: Double, rate: Double, seed: UInt64, leftward: Bool) -> (left: [Float], right: [Float]) {
        var random = Random(state: seed &* 0x9E37_79B9_7F4A_7C15 | 1)
        let moving = max(seconds, 0.12), count = Int((moving + 0.22) * rate)
        var left = [Float](repeating: 0, count: count), right = left
        // How stiff and how close this sheet is.
        let tone = 0.85 + 0.35 * random.unit(), body = 0.8 + 0.4 * random.unit()
        // A quick turn is louder and brighter.
        let force = min(max(0.55 / moving, 0.6), 1.5)
        var low = 0.0, band = 0.0, soft = 0.0, flutter = 0.0, flutterTo = 0.0, crack = 0.0, crackBand = 0.0, crackLow = 0.0, crackTone = 0.5
        var pat = 0.0, pat2 = 0.0, peak = 0.0
        let step = 1 / rate
        for i in 0 ..< count {
            let time = Double(i) * step, t = time / moving
            let white = random.unit() * 2 - 1
            // Rustle: a band of noise that rises while the sheet lifts and falls as it settles.
            if i % max(Int(rate / 70), 1) == 0 { flutterTo = 0.12 + 0.88 * pow(random.unit(), 1.6) }
            flutter += (flutterTo - flutter) * min(130 * step, 1)
            let swell = t < 1 ? pow(sin(.pi * pow(t, 0.75)), 1.4) * (0.75 + 0.25 * sin(5 * t)) + 0.1 * min(t * 8, 1) : 0
            let centre = min((1500 + 2600 * sin(.pi * min(t, 1))) * tone * (0.8 + 0.2 * force), rate * 0.2)
            let f = 2 * sin(.pi * centre * step)
            let high = white - low - 0.9 * band
            band += f * high
            low += f * band
            // Paper hisses less than plain noise.
            soft += (band - soft) * min(2 * .pi * 5200 * tone * step, 1)
            var sample = soft * swell * flutter * 0.8 * force
            // Crackles: rare in the middle, dense where the sheet bends at the start and before it lands.
            let bend = t < 1 ? 0.7 + exp(-pow((t - 0.16) / 0.12, 2)) + 0.8 * exp(-pow((t - 0.82) / 0.12, 2)) : 0
            if random.unit() < 85 * bend * force * step {
                crack = 0.2 + 0.8 * pow(random.unit(), 3)
                crackTone = min(2 * sin(.pi * min((2200 + 4200 * random.unit()) * tone, rate * 0.22) * step), 1.2)
            }
            crack *= exp(-step / 0.0016)
            let crackHigh = white * crack - crackLow - 0.5 * crackBand
            crackBand += crackTone * crackHigh
            crackLow += crackTone * crackBand
            sample += crackBand * 1.1
            // The pat: soft and low, with a little paper in it.
            if time >= moving {
                let after = time - moving
                pat += (white - pat) * min(2 * .pi * 280 * body * step, 1)
                pat2 += (pat - pat2) * min(2 * .pi * 520 * body * step, 1)
                sample += pat2 * 3.2 * exp(-after / 0.03) * min(after / 0.002, 1) * force + soft * 0.35 * exp(-after / 0.03) * force
            }
            // Ends without a click.
            sample *= min(1, Double(count - i) / (0.02 * rate)) * min(1, time / 0.006)
            let side = (min(t, 1) * 2 - 1) * (leftward ? -0.55 : 0.55)
            left[i] = Float(sample * cos((side + 1) * .pi / 4))
            right[i] = Float(sample * sin((side + 1) * .pi / 4))
            peak = max(peak, abs(sample))
        }
        // A few crackles stand far above the rest. Rounding them off lets the whole page be heard at the same peak.
        let drive = Float(peak > 0 ? 2.4 / peak : 0), top = Float(0.6)
        return (left.map { tanh($0 * drive) * top }, right.map { tanh($0 * drive) * top })
    }

    /// How loud a page is for a place of the volume slider (0 to 1). Two quick pages together stay below full scale. Hearing is not linear: without the root, the lower half is almost silent.
    public static func level(volume: Double) -> Double { 0.8 * min(max(volume, 0), 1).squareRoot() }

    private struct Random {
        var state: UInt64
        mutating func unit() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state >> 11) / Double(1 << 53)
        }
    }
}
