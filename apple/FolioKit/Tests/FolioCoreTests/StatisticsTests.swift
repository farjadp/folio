import XCTest
@testable import FolioCore

final class StatisticsTests: XCTestCase {
    private let calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Toronto")!
        return c
    }()
    private func at(_ text: String) -> Date { parseStamp(text)! }
    private func session(_ start: String, to end: String? = nil, active seconds: Double, book: String = "a", pages: Int? = nil) -> ReadingSession {
        ReadingSession(id: UUID().uuidString, editionId: book, startAt: start, endAt: end, activeSeconds: seconds, pagesTurned: pages)
    }

    func testNothingReadYet() {
        let s = ReadingStatistics([], now: at("2026-12-28T15:00:00.000Z"), calendar: calendar)
        XCTAssertEqual([s.total, s.today], [0, 0])
        XCTAssertEqual([s.streak, s.longestStreak, s.daysRead], [0, 0, 0])
        XCTAssertEqual(s.bars(.week).count, 7)
    }

    func testDaysFollowTheReadersClockNotUTC() {
        // 02:00 UTC on the 28th is still the evening of the 27th in Toronto.
        let s = ReadingStatistics([session("2026-12-28T02:00:00.000Z", active: 600)], now: at("2026-12-28T15:00:00.000Z"), calendar: calendar)
        XCTAssertEqual(s.today, 0)
        XCTAssertEqual(s.bars(.week).map(\.seconds), [0, 0, 0, 0, 0, 600, 0])
        XCTAssertEqual(s.streak, 1, "yesterday still counts until today is over")
    }

    func testReadingPastMidnightIsSplit() {
        // 23:30 to 00:30 local, 50 minutes active.
        let s = ReadingStatistics([session("2026-12-28T04:30:00.000Z", to: "2026-12-28T05:30:00.000Z", active: 3000)], now: at("2026-12-28T15:00:00.000Z"), calendar: calendar)
        XCTAssertEqual(s.today, 1500, accuracy: 0.001)
        XCTAssertEqual(s.total, 3000)
        XCTAssertEqual(s.streak, 2)
    }

    func testStreakBreaksAndLongestStays() {
        let days = ["20", "21", "22", "25"].map { session("2026-12-\($0)T15:00:00.000Z", active: 60) }
        let s = ReadingStatistics(days, now: at("2026-12-28T15:00:00.000Z"), calendar: calendar)
        XCTAssertEqual([s.streak, s.longestStreak, s.daysRead], [0, 3, 4])
    }

    func testBooksMonthsAndPace() {
        let s = ReadingStatistics([
            session("2026-11-02T15:00:00.000Z", active: 100, book: "b"), session("2026-12-01T15:00:00.000Z", active: 400, pages: 8), session("2026-12-02T15:00:00.000Z", active: 200, pages: 4),
        ], now: at("2026-12-28T15:00:00.000Z"), calendar: calendar)
        XCTAssertEqual(s.books.map(\.editionId), ["a", "b"])
        XCTAssertEqual(s.bars(.year).suffix(2).map(\.seconds), [100, 600])
        XCTAssertEqual(s.pages, 12)
        XCTAssertEqual(s.secondsLeft(in: "a", pagesLeft: 10), 500)
        XCTAssertNil(s.secondsLeft(in: "b", pagesLeft: 10), "no page was turned, so there is no pace")
    }

    func testClockStopsWhenNobodyIsThere() {
        let t = at("2026-12-28T15:00:00.000Z")
        var clock = ReadingClock(patience: 180)
        clock.tick(at: t.addingTimeInterval(50))
        XCTAssertEqual(clock.seconds, 0, "nothing counts before the first sign of a reader")
        clock.sign(at: t)
        clock.tick(at: t.addingTimeInterval(60))
        XCTAssertEqual(clock.seconds, 60)
        clock.tick(at: t.addingTimeInterval(5000))
        XCTAssertEqual(clock.seconds, 180)
        clock.sign(at: t.addingTimeInterval(6000))
        clock.pause(at: t.addingTimeInterval(6010))
        clock.tick(at: t.addingTimeInterval(9000))
        XCTAssertEqual(clock.seconds, 190)
    }
}
