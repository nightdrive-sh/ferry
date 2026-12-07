import XCTest

/// iPadOS's window controls (the three dots, top left of an app in a window) leave the title row alone, in the demo (no
/// mock asked). Needs an iPad with Windowed Apps on, the simulator's default. With FERRY_SHOTS set
/// (`TEST_RUNNER_FERRY_SHOTS=<folder> ios/uitest.sh …`) it saves a picture of each window there.
@MainActor
final class WindowControlsTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["FERRY_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appending(path: "window-\(name).png"))
    }

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Drags the window's bottom right corner there
    private func resize(to x: CGFloat, _ y: CGFloat) {
        let w = app.windows.firstMatch.frame
        at(w.maxX - 6, w.maxY - 6).press(forDuration: 0.3, thenDragTo: at(x, y), withVelocity: .slow, thenHoldForDuration: 0.3)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    /// The title row's icon isn't an accessibility element: it is 36 points wide and 12 before the title
    private func assertClear(_ name: String) {
        shot(name)
        let controls = springboard.buttons["window-controls:fi.feature.ferry"].firstMatch
        XCTAssertTrue(controls.waitForExistence(timeout: 5), "\(name): no window controls")
        let title = app.staticTexts["Ferry"].firstMatch.frame
        let icon = CGRect(x: title.minX - 48, y: title.midY - 18, width: 36, height: 36)
        XCTAssertFalse(controls.frame.intersects(icon.union(title)), "\(name): controls \(controls.frame), icon \(icon)")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(app.settingsButton.frame), "\(name): settings \(app.settingsButton.frame) in \(window)")
    }

    func testTheWindowControlsDontCoverTheTitleRow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad has windows")
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-pasteHelpSeen", "YES", "-notificationsAsked", "YES"]
        app.launch()
        let tryIt = app.buttons["Try without a computer"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 10))
        let screen = springboard.frame
        resize(to: 400, 500)   // smaller than iPadOS lets it: the smallest window
        shot("setup-smallest")
        tryIt.tap()
        XCTAssertTrue(app.online("2/2 online").waitForExistence(timeout: 5))
        assertClear("smallest")

        app.settingsButton.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("smallest-settings")
        app.buttons["Done"].tap()
        app.buttons["Type a text"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("smallest-compose")
        app.buttons["Cancel"].tap()

        resize(to: screen.width - 100, screen.height - 180)   // about as wide as the column, which starts at the corner
        assertClear("wide")
        resize(to: screen.width - 40, screen.height - 180)    // wider than the column, which is centred
        assertClear("wider")

        // Full screen there are no controls, and the title row is flush with the column as on an iPhone
        resize(to: screen.width - 2, screen.height - 2)
        shot("full")
        XCTAssertEqual(app.windows.firstMatch.frame.size, screen.size)
        XCTAssertEqual(app.staticTexts["Ferry"].firstMatch.frame.minX - 48, app.buttons["Type a text"].frame.minX, accuracy: 1)
    }
}
