import XCTest

/// T08: what comes out of the mixer, not only what was asked for.
final class SoundTests: FolioTestCase {
    /// Measured over about 0.1 s, so a little lower than in `PageCurlTests`. Loudest moment since the last sound was asked for, in dBFS.
    private func heard(_ app: XCUIApplication) -> (peak: Int, loudest: Int, clipped: Int) {
        let parts = app.staticTexts["heard"].label.split(separator: " ").compactMap { Int($0) }
        return parts.count == 3 ? (parts[0], parts[1], parts[2]) : (-100, -100, 0)
    }
    private func assertHeard(_ app: XCUIApplication, _ moment: String, atLeast: Int = -27, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 1.5)
        let now = heard(app)
        add(XCTAttachment(string: "\(moment): peak \(now.peak), loudest \(now.loudest) dBFS, clipped \(now.clipped)"))
        print("HEARD \(moment): peak \(now.peak) loudest \(now.loudest) clipped \(now.clipped)")
        XCTAssertGreaterThanOrEqual(now.loudest, atLeast, moment, line: line)
        XCTAssertEqual(now.clipped, 0, "\(moment) is distorted", line: line)
    }
    private func openWithSound(_ extra: [String: String] = [:]) throws -> XCUIApplication {
        continueAfterFailure = true
        let app = try openEnglish(extra: ["FOLIO_TEST_SOUND": "1"].merging(extra) { $1 })
        // Some build machines have no sound output at all.
        try XCTSkipIf(app.staticTexts["heard"].label == "no output", "no sound output on this machine")
        return app
    }
    private func turnAndListen(_ app: XCUIApplication, _ moment: String, line: UInt = #line) {
        app.buttons[app.buttons["Next page"].isEnabled ? "Next page" : "Previous page"].tap()
        assertHeard(app, moment, line: line)
    }

    /// Presses a test button and makes sure that it was really pressed.
    private func probe(_ app: XCUIApplication, _ name: String) {
        let before = Int(app.staticTexts["events"].label) ?? 0
        app.buttons[name].tap()
        expect(app.staticTexts["events"], "\(before + 1)")
    }

    func testEveryTurnIsHeard() throws {
        let app = try openWithSound()
        turnAndListen(app, "first turn")
        turnAndListen(app, "second turn")
        probe(app, "probe interrupt")
        turnAndListen(app, "after an interruption")
        probe(app, "probe route")
        turnAndListen(app, "after a route change")
        probe(app, "probe reset")
        turnAndListen(app, "after the audio service restarted")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 8)
        app.activate()
        Thread.sleep(forTimeInterval: 2)
        turnAndListen(app, "after background")
        app.buttons["Library"].tap()
        app.buttons["book"].firstMatch.tap()
        turnAndListen(app, "after closing and opening the book")
    }

    func testTheBackgroundComesBackByItself() throws {
        let app = try openWithSound(["FOLIO_TEST_AMBIENCE": "rain"])
        assertHeard(app, "rain", atLeast: -45)
        for (name, moment) in [("interrupt", "an interruption"), ("route", "a route change"), ("reset", "a restarted audio service")] {
            probe(app, "probe \(name)")
            probe(app, "probe clear")
            assertHeard(app, "rain after \(moment)", atLeast: -45)
        }
        turnAndListen(app, "turn over rain")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 8)
        app.activate()
        Thread.sleep(forTimeInterval: 2)
        probe(app, "probe clear")
        assertHeard(app, "rain after background", atLeast: -45)
    }

    func testASampleCanBeHeardFromTheSettings() throws {
        let app = try openWithSound()
        app.buttons["Settings"].tap()
        let sample = app.buttons["sample"]
        find(sample, in: app)
        sample.tap()
        XCTAssertTrue(app.staticTexts["sample-result"].waitForExistence(timeout: 5), "tells what to check when nothing is heard")
        assertHeard(app, "sample")
        keep("50-sound-sample")
        sample.tap()
        assertHeard(app, "second sample")
    }
}
