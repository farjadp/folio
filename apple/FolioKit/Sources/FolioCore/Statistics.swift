import Foundation

/// Reading numbers, worked out on this device from its own sessions. Nothing here is ever sent.
public struct ReadingStatistics: Sendable, Equatable {
    public struct Bar: Identifiable, Sendable, Equatable {
        public let start: Date
        public let seconds: Double
        public var id: Date { start }
    }
    public struct BookTime: Identifiable, Sendable, Equatable {
        public let editionId: String
        public let seconds: Double
        public let pages: Int
        public var id: String { editionId }
    }
    public enum Span: String, CaseIterable, Sendable { case week, month, year }

    public private(set) var total = 0.0
    public private(set) var today = 0.0
    public private(set) var pages = 0
    public private(set) var daysRead = 0
    /// Days in a row up to today. A day without reading yet does not break it before midnight.
    public private(set) var streak = 0
    public private(set) var longestStreak = 0
    /// Most time first.
    public private(set) var books: [BookTime] = []
    private var perDay: [Date: Double] = [:]
    private let calendar: Calendar
    private let now: Date

    public init(_ sessions: [ReadingSession], now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        self.now = now
        var perBook: [String: (seconds: Double, pages: Int)] = [:]
        for s in sessions where s.activeSeconds > 0 {
            guard let start = parseStamp(s.startAt) else { continue }
            total += s.activeSeconds
            pages += s.pagesTurned ?? 0
            let sofar = perBook[s.editionId] ?? (0, 0)
            perBook[s.editionId] = (sofar.seconds + s.activeSeconds, sofar.pages + (s.pagesTurned ?? 0))
            for (day, seconds) in Self.split(start: start, end: s.endAt.flatMap(parseStamp), active: s.activeSeconds, calendar) { perDay[day, default: 0] += seconds }
        }
        books = perBook.map { BookTime(editionId: $0.key, seconds: $0.value.seconds, pages: $0.value.pages) }.sorted { ($0.seconds, $1.editionId) > ($1.seconds, $0.editionId) }
        let thisDay = calendar.startOfDay(for: now)
        today = perDay[thisDay] ?? 0
        daysRead = perDay.count
        var run = 0
        var last: Date?
        for day in perDay.keys.sorted() {
            run = last.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day ? run + 1 : 1
            longestStreak = max(longestStreak, run)
            last = day
        }
        if let last, let yesterday = calendar.date(byAdding: .day, value: -1, to: thisDay), last >= yesterday { streak = run }
    }

    /// Reading past midnight belongs to both days, in proportion to the clock.
    private static func split(start: Date, end: Date?, active: Double, _ calendar: Calendar) -> [(Date, Double)] {
        let first = calendar.startOfDay(for: start)
        guard let end, end > start, let next = calendar.date(byAdding: .day, value: 1, to: first), end > next else { return [(first, active)] }
        let before = active * next.timeIntervalSince(start) / end.timeIntervalSince(start)
        return [(first, before), (next, active - before)]
    }

    /// Every day of the last 7 or 30, or every month of the last 12, empty ones too.
    public func bars(_ span: Span) -> [Bar] {
        let unit: Calendar.Component = span == .year ? .month : .day
        let count = span == .week ? 7 : span == .month ? 30 : 12
        guard let current = calendar.dateInterval(of: unit, for: now)?.start else { return [] }
        return (0 ..< count).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: unit, value: -back, to: current) else { return nil }
            let seconds = unit == .day ? perDay[start] ?? 0
                : perDay.reduce(0) { calendar.isDate($1.key, equalTo: start, toGranularity: .month) ? $0 + $1.value : $0 }
            return Bar(start: start, seconds: seconds)
        }
    }

    /// Time left in a book at the reader's own pace. nil until there is enough reading to say anything.
    public func secondsLeft(in editionId: String, pagesLeft: Int) -> Double? {
        guard pagesLeft > 0, let book = books.first(where: { $0.editionId == editionId }), book.pages >= 5, book.seconds >= 120 else { return nil }
        return book.seconds / Double(book.pages) * Double(pagesLeft)
    }
}

/// Counts time while a reader is present. A book left open on the table stops counting after `patience` seconds.
public struct ReadingClock: Sendable {
    public let patience: Double
    public private(set) var seconds = 0.0
    private var lastSign: Date?
    private var counted: Date?

    public init(patience: Double = 180) { self.patience = patience }

    /// A page turn, a touch, a stroke of the pen.
    public mutating func sign(at now: Date) {
        tick(at: now)
        lastSign = now
        counted = now
    }

    public mutating func tick(at now: Date) {
        guard let lastSign, let counted else { return }
        let until = min(now, lastSign.addingTimeInterval(patience))
        guard until > counted else { return }
        seconds += until.timeIntervalSince(counted)
        self.counted = until
    }

    /// The book was closed or the app left the screen.
    public mutating func pause(at now: Date) {
        tick(at: now)
        lastSign = nil
        counted = nil
    }
}

/// UTC with milliseconds, the same text as JavaScript's toISOString().
public func isoStamp(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt))
}
public func parseStamp(_ text: String) -> Date? {
    try? Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt).parse(text)
}
