import XCTest

/// The window's shape as the device turns, in the demo (no mock asked). On an iPad Ferry follows the window, in any
/// orientation: an iPhone-only app ran there in a portrait-shaped window with its UI turned 90° in landscape. On an
/// iPhone it stays in portrait. With FERRY_SHOTS set (`TEST_RUNNER_FERRY_SHOTS=<folder> ios/uitest.sh …`) it saves a
/// picture of each orientation there.
@MainActor
final class OrientationTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["FERRY_SHOTS"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appending(path: "\(device)-\(name).png"))
    }

    func testTheWindowFollowsTheIPadAndStaysPortraitOnTheIPhone() {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-pasteHelpSeen", "YES", "-notificationsAsked", "YES"]
        app.launch()
        let tryIt = app.buttons["Try without a computer"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 10))
        tryIt.tap()
        XCTAssertTrue(app.online("2/2 online").waitForExistence(timeout: 5))

        let pad = UIDevice.current.userInterfaceIdiom == .pad
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait),
                                    ("landscape", .landscapeLeft),
                                    ("landscape-right", .landscapeRight),
                                    ("portrait-again", .portrait)] {
            XCUIDevice.shared.orientation = orientation
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))   // the rotation's animation
            shot(name)
            let window = app.windows.firstMatch.frame
            // On an iPad the window takes the device's shape; on an iPhone it stays portrait
            // On an iPad the window takes the device's shape when it fills the screen (a window of its own in
            // iPadOS's windowed mode is any shape its user gave it); on an iPhone it stays portrait
            let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
            if !pad || window.size == screen.size {
                XCTAssertEqual(window.width > window.height, pad && orientation.isLandscape, "\(name): window \(window)")
            }
            // The UI is upright and fills the window: the title row is above the send bar, both inside it
            let settings = app.settingsButton.frame
            let type = app.buttons["Type a text"].frame
            XCTAssertLessThan(settings.midY, type.midY, "\(name): settings \(settings), send bar \(type)")
            XCTAssertTrue(window.contains(settings) && window.contains(type), "\(name): \(settings) \(type) in \(window)")
            XCTAssertGreaterThan(type.maxY, window.maxY - 150, "\(name): the send bar sits at the bottom")
            // The column stays readable however wide the window: the send bar isn't one button across the screen
            let bar = app.buttons["sendClipboard"].frame
            XCTAssertLessThanOrEqual(bar.width, 640, "\(name): send bar \(bar)")
        }
    }
}
