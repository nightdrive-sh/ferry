import XCTest

/// Setup in an iPad's smallest window: each state's texts and buttons can be reached, by scrolling where they don't fit,
/// clear of the window controls. Needs an iPad with Windowed Apps on, the simulator's default. With FERRY_SHOTS set, as
/// in WindowControlsTests, it saves pictures there, and on an iPhone too, where only the pictures are of interest.
@MainActor
final class SetupWindowTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var app: XCUIApplication!
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["FERRY_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appending(path: "setup-\(name).png"))
    }

    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(1.5)) }

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Drags the window's bottom right corner there
    private func resize(to x: CGFloat, _ y: CGFloat) {
        guard isPad else { return }
        let w = app.windows.firstMatch.frame
        at(w.maxX - 6, w.maxY - 6).press(forDuration: 0.3, thenDragTo: at(x, y), withVelocity: .slow, thenHoldForDuration: 0.3)
        settle()
    }

    private func launch(_ args: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-pasteHelpSeen", "YES", "-notificationsAsked", "YES"] + args
        app.launch()
        XCTAssertTrue(app.buttons["Scan QR Code"].waitForExistence(timeout: 10))
        shrink()
    }

    /// To the smallest window: the drag goes further than iPadOS lets it. One right after the launch doesn't always take,
    /// and a link can open the app full screen again.
    private func shrink() {
        guard isPad else { return }
        settle()
        for _ in 0..<4 where app.windows.firstMatch.frame.width > 400 { resize(to: 300, 300) }
        XCTAssertLessThan(app.windows.firstMatch.frame.width, 400)
    }

    private func scrollDown(_ distance: CGFloat = 150) {
        let w = app.windows.firstMatch.frame
        let from = w.minY + w.height * 0.75
        at(w.midX, from).press(forDuration: 0.05, thenDragTo: at(w.midX, from - distance), withVelocity: .slow,
                               thenHoldForDuration: 0.2)
    }

    /// Goes down the view from its top: each element, in order, is whole inside the window and beside the controls.
    private func assertReachable(_ name: String, _ elements: [XCUIElement]) {
        shrink()
        settle()
        shot(name)
        guard isPad else { return }
        let controls = springboard.buttons["window-controls:fi.feature.ferry"].firstMatch
        XCTAssertTrue(controls.waitForExistence(timeout: 5), "\(name): no window controls")
        let window = app.windows.firstMatch.frame
        for e in elements {
            func clear() -> Bool { window.insetBy(dx: 0, dy: 4).contains(e.frame) && !controls.frame.intersects(e.frame) }
            for _ in 0..<12 where !clear() {
                // No further than its end needs: a large text is almost as high as the window
                scrollDown(min(max(e.frame.maxY - window.maxY + 24, 30), window.height * 0.4))
            }
            XCTAssertTrue(clear(), "\(name): \(e) at \(e.frame) in \(window)")
        }
        shot(name + "-end")
    }

    private func text(_ start: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private var head: [XCUIElement] { [app.staticTexts["Ferry"], text("Send the clipboard")] }
    private var foot: [XCUIElement] { [text("The QR code is under"), app.descendants(matching: .any)["Get Ferry for your computer"].firstMatch] }
    private var choices: [XCUIElement] {
        [app.buttons["Scan QR Code"], app.buttons["Type a Computer's Name"], app.buttons["Try without a computer"]]
    }

    private func link(_ address: String) -> URL { URL(string: "https://nightdrive.sh/ferry/add#" + address)! }

    func testTheFirstLaunch() {
        launch()
        assertReachable("start", head + choices + foot)
        guard isPad else { return }
        resize(to: springboard.frame.width - 2, springboard.frame.height - 2)
        shot("full")
        XCTAssertEqual(app.windows.firstMatch.frame.size, springboard.frame.size)
    }

    func testTheLargestText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        assertReachable("largest-text", head + choices + foot)
    }

    /// The same view in a sheet, over Settings; pulling it down from its top still closes it
    func testAddingAComputer() {
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-mock", "-pasteHelpSeen", "YES", "-notificationsAsked", "YES"]
        app.launch()
        XCTAssertTrue(app.online("2/2 online").waitForExistence(timeout: 10))
        shrink()
        app.settingsButton.tap()
        let add = app.buttons["Add a Computer"]
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        for _ in 0..<6 where !add.isHittable { scrollDown() }
        add.tap()
        let scan = app.buttons["Scan QR Code"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        assertReachable("adding", [text("Send the clipboard"), scan, app.buttons["Type a Computer's Name"]] + foot)
        for _ in 0..<3 where scan.exists {
            app.windows.firstMatch.swipeDown(velocity: .fast)
            settle()
        }
        XCTAssertFalse(scan.exists)
    }

    func testAProblemUnderTheTypedName() {
        launch()
        let type = app.buttons["Type a Computer's Name"]
        for _ in 0..<6 where !type.isHittable { scrollDown() }
        type.tap()
        let field = app.textFields["Computer name"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("nosuchhost")
        settle()
        shot("typing")
        field.typeText("\n")
        let problem = text("Type the full name")
        XCTAssertTrue(problem.waitForExistence(timeout: 10))
        assertReachable("typed-problem", [field, problem, app.buttons["Scan QR Code"], app.buttons["Try without a computer"]] + foot)
    }

    func testALinkRefused() {
        launch()
        app.open(link("https://muu.example/ferry/"))
        let problem = text("muu.example isn't")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        assertReachable("refused", head + [problem] + choices + foot)
    }

    func testTheQuestion() {
        launch()
        app.open(link("https://nightdrive.tail1234.ts.net/ferry/"))
        let question = text("Connect to nightdrive")
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        assertReachable("question", head + [question, text("What you send"), app.buttons["Connect"], app.buttons["Cancel"]] + foot)
    }

    func testWaitingForAComputer() {
        XCTAssertEqual(mock("DELETE", "/mock/cert", port: 47273)?["ok"] as? Bool, true)   // Studio, as in SetupTests
        launch()
        app.open(link("http://127.0.0.1:47273/ferry/"))
        let connect = app.buttons["Connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        shrink()
        for _ in 0..<6 where !connect.isHittable { scrollDown() }
        connect.tap()
        XCTAssertTrue(text("Waiting for").waitForExistence(timeout: 15))
        assertReachable("waiting", [text("Waiting for"), text("A computer just set up"), app.buttons["Cancel"]] + foot)
    }
}
