import Foundation

public enum Rotation: Int, Sendable, CaseIterable {
    case none = 0, quarter = 90, half = 180, threeQuarter = 270

    public init(degrees: Int) {
        let steps = Int((Double(degrees) / 90).rounded())
        self = Rotation(rawValue: ((steps * 90) % 360 + 360) % 360) ?? .none
    }
}

public struct NormPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    /// Page space to what is on screen after a clockwise rotation. Both are 0...1, top-left origin.
    public func toDisplay(_ r: Rotation) -> NormPoint {
        switch r {
        case .none: self
        case .quarter: NormPoint(1 - y, x)
        case .half: NormPoint(1 - x, 1 - y)
        case .threeQuarter: NormPoint(y, 1 - x)
        }
    }

    public func fromDisplay(_ r: Rotation) -> NormPoint {
        switch r {
        case .none: self
        case .quarter: NormPoint(y, 1 - x)
        case .half: NormPoint(1 - x, 1 - y)
        case .threeQuarter: NormPoint(1 - y, x)
        }
    }
}

/// Which pages lie open together. The first page is a cover and lies alone, as in a printed book.
public enum Spread {
    public static func start(of page: Int, twoUp: Bool) -> Int {
        guard twoUp, page > 0 else { return max(page, 0) }
        return page % 2 == 1 ? page : page - 1
    }

    /// First page of the next opening, or nil at the end of the book.
    public static func next(after page: Int, count: Int, twoUp: Bool) -> Int? {
        let from = start(of: page, twoUp: twoUp)
        let to = from + (twoUp && from > 0 ? 2 : 1)
        return to < count ? to : nil
    }

    public static func previous(before page: Int, twoUp: Bool) -> Int? {
        let from = start(of: page, twoUp: twoUp)
        guard from > 0 else { return nil }
        return max(from - (twoUp ? 2 : 1), 0)
    }

    public static func pages(at page: Int, count: Int, twoUp: Bool) -> ClosedRange<Int> {
        let from = start(of: page, twoUp: twoUp)
        return from ... (twoUp && from > 0 && from + 1 < count ? from + 1 : from)
    }
}
