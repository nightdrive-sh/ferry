import XCTest

/// Notifications end to end in the simulator: the mock computer encrypts and signs as bin/ferry does, the local relay
/// (ios/uitest.sh) hands the push to the simulator with simctl, and the app's extension opens it. The clipboard after a
/// tap is printed by uitest.sh (`simctl pbpaste`): the test runner reading it would stop at iOS's Paste prompt.
@MainActor
final class NotificationTests: XCTestCase {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    /// What these tests left on MacBook goes: ReceivedTests looks for the mock's own rows, which newer ones would push
    /// off the screen of a lazy list.
    override func tearDown() { mock("DELETE", "/mock/left") }

    func start() {
        // The app starts over with -reset; the mock would still notify the last test's subscription, and a tap on that
        // banner names an address the fresh app never made
        for port in [47271, 47272] { mock("DELETE", "/mock/subs", port: port) }
        wakeNightdrive()   // a test before may have left it asleep
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-mock", "-pasteHelpSeen", "YES", "-notificationsAsked", "NO",
                               "-relay", "http://127.0.0.1:47280/", "-fakeToken"]
        app.launch()
        turnOnNotifications()
        waitForSubscription()
    }

    /// The prompt after setup, then iOS's own question (asked only the first time this simulator runs Ferry).
    func turnOnNotifications() {
        let turnOn = app.buttons["Turn On Notifications"]
        XCTAssertTrue(turnOn.waitForExistence(timeout: 10))
        turnOn.tap()
        // The second button allows, in whatever language the simulator speaks ("Allow", "Salli")
        let alert = springboard.alerts.firstMatch
        if alert.waitForExistence(timeout: 5) { alert.buttons.element(boundBy: 1).tap() }
    }

    /// The app registers at the relay and subscribes on the mock computers in the background.
    func waitForSubscription(file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date.now.addingTimeInterval(20)
        while Date.now < deadline {
            if let subs = mock("GET", "/mock/subs")?["subs"] as? [String], !subs.isEmpty { return }
            RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        }
        XCTFail("the app never subscribed on MacBook", file: file, line: line)
    }

    func banner(_ text: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The simulator doesn't run notification service extensions for simulated pushes, so the banner there is the
    /// relay's fallback line; on a phone it is the text itself (docs/testing-on-device.md). The tap opens either.
    func ferryBanner(_ text: String) -> XCUIElement {
        springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS 'Something arrived'", text)).firstMatch
    }

    func testTapCopiesText() {
        start()
        XCUIDevice.shared.press(.home)
        // Truly in the background first: a push that lands while the app is still on screen shows no banner, by design
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(1.5))
        mock("POST", "/mock/leave", ["text": "424242"])
        let notification = ferryBanner("424242")
        XCTAssertTrue(notification.waitForExistence(timeout: 10))
        let changes = clipboardChanges
        notification.tap()
        assertCopiedToast(in: app, timeout: 8)   // Ferry is open, and says it copied
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(waitForCopy(since: changes))
        // A code leaves MacBook's box only once the app has copied it (docs/protocol.md › Codes and passwords)
        let end = Date.now.addingTimeInterval(8)
        while boxHolds("424242"), Date.now < end { RunLoop.current.run(until: .now.addingTimeInterval(0.2)) }
        XCTAssertFalse(boxHolds("424242"))
    }

    /// Task 1802: opened from its notification, a text shows at once, not once every computer has answered. Nightdrive
    /// sleeps meanwhile (its requests run out of time), as one of the owner's computers often does; the phone's
    /// Tailscale waking up on a real iPhone can't be had here. Timed from when XCUITest's tap returns (it waits about
    /// 2 s for the app to settle), and its first look at the app takes a second or so of its own: before the fix the
    /// row came after 7 s more.
    func testTappedTextShowsAtOnce() {
        defer { wakeNightdrive() }
        let tapped = tapNotice(leaving: "See you at eight")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See you at eight'")).firstMatch
            .waitForExistence(timeout: 30))
        let shown = Date.now.timeIntervalSince(tapped)
        print("timing: after the tap the text showed in \(String(format: "%.2f", shown)) s")
        XCTAssertLessThan(shown, 2.5)
    }

    /// The same for a code, timed without XCUITest's look at the app: it leaves MacBook's box only once the app has
    /// found it there and copied it (docs/protocol.md › Codes and passwords). Before the fix that took 17 s more.
    func testTappedCodeCopiesAtOnce() {
        defer { wakeNightdrive() }
        let tapped = tapNotice(leaving: "552211")
        var copied: TimeInterval?
        while copied == nil, Date.now.timeIntervalSince(tapped) < 30 {
            if !boxHolds("552211") { copied = Date.now.timeIntervalSince(tapped) }
            RunLoop.current.run(until: .now.addingTimeInterval(0.05))
        }
        print("timing: after the tap the code was copied and left the box in \(String(format: "%.2f", copied ?? -1)) s")
        XCTAssertLessThan(try XCTUnwrap(copied), 0.5)
    }

    /// Leaves text on MacBook with Ferry in the background and Nightdrive asleep, taps its notification, and returns
    /// when the tap was done.
    func tapNotice(leaving text: String) -> Date {
        start()
        mock("POST", "/mock/asleep", ["seconds": "40"], port: 47272)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(springboard.wait(for: .runningForeground, timeout: 5))
        RunLoop.current.run(until: .now.addingTimeInterval(1.5))
        mock("POST", "/mock/leave", ["text": text])
        let notification = ferryBanner(text)
        XCTAssertTrue(notification.waitForExistence(timeout: 10))
        let start = Date.now
        notification.tap()
        print("timing: the tap itself took \(String(format: "%.2f", Date.now.timeIntervalSince(start))) s")
        return .now
    }

    /// The tests after these, and ReceivedTests, count on Nightdrive answering.
    func wakeNightdrive() { mock("POST", "/mock/asleep", ["seconds": "0"], port: 47272) }

    /// Whether MacBook's box (as the mock tells it) still holds a text for the phone.
    func boxHolds(_ text: String) -> Bool {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:47271/ferry/api/items")!)
        req.setValue("1", forHTTPHeaderField: "X-Ferry")
        let done = expectation(description: "items")
        nonisolated(unsafe) var holds = true
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let box = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let items = box?["items"] as? [[String: Any]] ?? []
            holds = items.contains { $0["to"] as? String == "phone" && $0["text"] as? String == text }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        return holds
    }

    func testForegroundShowsNoBanner() {
        start()
        mock("POST", "/mock/leave", ["text": "777001"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '777001'")).firstMatch
            .waitForExistence(timeout: 6))
        XCTAssertFalse(ferryBanner("777001").exists)
    }
}
