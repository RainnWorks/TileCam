import XCTest

/// App Store capture driver (NOT a pass/fail test). Drives the real app against the
/// public demo go2rtc server and saves the raw frames and timing marks that
/// `marketing/appstore/` turns into screenshots and app previews.
///
/// Skipped unless the runner sets `TILECAM_APPSTORE_CAPTURE=1`, so it never runs in
/// normal test suites. Run by `.github/workflows/appstore-capture.yml`:
///   - `testScreens` saves one screenshot per story beat as an xcresult attachment.
///   - `testPreview` plays the preview storyboard while the workflow records the
///     simulator screen; it writes `mark <name> <unix time>` lines to
///     `TILECAM_CAPTURE_MARKS` so the edit can find each beat.
///   - `testWatchRelay` sends cameras to the paired Apple Watch simulator while the
///     workflow takes Watch screenshots.
///
/// Only the demo server's six sample clips are ever shown. Never point this at a
/// home server.
final class AppStoreCaptureTests: TileCamUITestCase {

    private static let demoServer = "https://tilecam-demo.thenairn.com"

    /// Grid order, chosen so the busiest, most colourful clips sit top left.
    private let cameras = ["puppies", "living_room", "garden", "kennel", "waterhole", "barn"]

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(env["TILECAM_APPSTORE_CAPTURE"] == "1",
                          "App Store capture runs only from the capture workflow")
        continueAfterFailure = true
    }

    // MARK: - Helpers

    private func launch(streams: [String], extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-uiTestServerURL", env["TILECAM_TEST_SERVER"] ?? Self.demoServer,
            "-uiTestStreams", streams.joined(separator: ","),
            "-uiTestForceWatchUnlock", "YES",
        ] + extra
        app.launch()
        return app
    }

    private func label(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ")
    }

    @discardableResult
    private func waitPlaying(_ app: XCUIApplication, _ names: [String], first: TimeInterval = 40) -> Bool {
        var ok = true
        for (i, name) in names.enumerated() {
            let found = app.otherElements["tile-\(name)-playing"]
                .waitForExistence(timeout: i == 0 ? first : 15)
            ok = ok && found
        }
        return ok
    }

    private func tile(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.otherElements["tile-\(name)-playing"]
    }

    /// Shows or hides the chrome (top bar, name bar, tile buttons). It auto-hides
    /// after 4 s, so check before toggling. Tapping a tile toggles it.
    private func chrome(_ app: XCUIApplication, _ visible: Bool, tapOn name: String) {
        let probe = app.buttons["Settings"]
        if probe.exists == visible { return }
        let t = tile(app, name)
        if t.exists { t.tap() } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        Thread.sleep(forTimeInterval: 0.7)
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    private func mark(_ name: String) {
        guard let path = env["TILECAM_CAPTURE_MARKS"] else { return }
        let line = "mark \(name) \(Date().timeIntervalSince1970)\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
        }
    }

    private func orient() {
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// Taps the motion button on a tile `times` times. The button only shows with the
    /// chrome on. Returns false if it was not found.
    @discardableResult
    private func cycleMotion(_ app: XCUIApplication, _ name: String, times: Int) -> Bool {
        let buttons = tile(app, name).buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Motion visualization'"))
        let scoped = app.otherElements["Stream: \(label(name))"].buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Motion visualization'"))
        let button = scoped.firstMatch.exists ? scoped.firstMatch : buttons.firstMatch
        for _ in 0..<times {
            chrome(app, true, tapOn: name)
            guard button.waitForExistence(timeout: 5) else { return false }
            button.tap()
            Thread.sleep(forTimeInterval: 0.4)
        }
        return true
    }

    // MARK: - Screenshots

    func testScreens() {
        // 1. The grid: six cameras, chrome hidden.
        var app = launch(streams: cameras)
        orient()
        waitPlaying(app, cameras)
        Thread.sleep(forTimeInterval: 4)
        snap("01-grid-chrome")
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("01-grid-clean")

        // 2. Zoom: pinch into the puppies tile.
        let pup = tile(app, "puppies")
        if pup.exists {
            pup.pinch(withScale: 2.6, velocity: 2.0)
            Thread.sleep(forTimeInterval: 2.5)
            snap("02-zoom-grid")
            chrome(app, true, tapOn: "puppies")
            Thread.sleep(forTimeInterval: 1)
            snap("02-zoom-grid-chrome")
            pup.pinch(withScale: 0.2, velocity: -3.0)
            Thread.sleep(forTimeInterval: 1)
        }
        app.terminate()

        // 2b. Zoom on a single camera, full screen.
        app = launch(streams: ["puppies"])
        orient()
        waitPlaying(app, ["puppies"])
        Thread.sleep(forTimeInterval: 2)
        snap("02-single-1x")
        tile(app, "puppies").pinch(withScale: 2.4, velocity: 2.0)
        Thread.sleep(forTimeInterval: 2.5)
        snap("02-single-zoom")
        app.terminate()

        // 3. Motion view, every mode, on a four-camera grid.
        let four = ["kennel", "puppies", "garden", "waterhole"]
        app = launch(streams: four)
        orient()
        waitPlaying(app, four)
        Thread.sleep(forTimeInterval: 2)
        for (i, mode) in ["breathing", "flow", "heatmap"].enumerated() {
            // The first tap turns Breathing on, each next tap moves on one mode.
            if cycleMotion(app, "kennel", times: i == 0 ? 1 : 1) {
                Thread.sleep(forTimeInterval: 4)
                snap("03-motion-\(mode)-chrome")
                chrome(app, false, tapOn: "garden")
                Thread.sleep(forTimeInterval: 2)
                snap("03-motion-\(mode)")
            }
        }
        app.terminate()

        // 4. Picture in Picture: leave the app with four cameras playing.
        app = launch(streams: four)
        orient()
        waitPlaying(app, four)
        Thread.sleep(forTimeInterval: 3)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        snap("04-pip-home")
        app.activate()
        Thread.sleep(forTimeInterval: 2)
        app.terminate()

        // 5. Two- and three-camera layouts (spares for the story).
        app = launch(streams: ["waterhole", "garden"])
        orient()
        waitPlaying(app, ["waterhole", "garden"])
        Thread.sleep(forTimeInterval: 3)
        chrome(app, false, tapOn: "waterhole")
        Thread.sleep(forTimeInterval: 1)
        snap("05-two")
        app.terminate()

        // 6. Settings: Keep Screen Awake, Dim Video, Background Audio.
        app = launch(streams: cameras)
        orient()
        waitPlaying(app, cameras)
        Thread.sleep(forTimeInterval: 2)
        let settings = app.buttons["Settings"]
        chrome(app, true, tapOn: cameras[0])
        if settings.waitForExistence(timeout: 5) {
            settings.tap()
            Thread.sleep(forTimeInterval: 2)
            snap("06-settings")
            app.buttons["Close"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }

        // 7. Watch settings panel on iPhone (unlocked).
        let watchSettings = app.buttons["watch-settings-button"]
        chrome(app, true, tapOn: cameras[0])
        if watchSettings.waitForExistence(timeout: 5) {
            watchSettings.tap()
            Thread.sleep(forTimeInterval: 2)
            snap("07-watch-settings")
            app.buttons["Close"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }

        // 8. Setup: server settings, Test, streams found.
        let server = app.buttons["Server settings"]
        chrome(app, true, tapOn: cameras[0])
        if server.waitForExistence(timeout: 5) {
            server.tap()
            Thread.sleep(forTimeInterval: 2)
            snap("08-setup-open")
            let test = app.buttons["Test connection"]
            if test.waitForExistence(timeout: 5) {
                test.tap()
                _ = app.staticTexts["6 streams found"].waitForExistence(timeout: 20)
                Thread.sleep(forTimeInterval: 1)
                snap("08-setup-found")
            }
        }
        app.terminate()
    }

    // MARK: - App preview storyboard

    /// About 40 s of action; the edit trims it to 15-30 s.
    func testPreview() {
        // Warm the server so the first tiles connect quickly on camera.
        var app = launch(streams: cameras)
        orient()
        waitPlaying(app, cameras)
        app.terminate()

        app = launch(streams: [])
        orient()
        let firstToken = app.buttons[label(cameras[0])]
        _ = firstToken.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 1.5)

        // Beat 1: tap names, tiles fill the grid one by one.
        mark("grid-start")
        for name in cameras {
            let token = app.buttons[label(name)]
            if token.waitForExistence(timeout: 5) {
                token.tap()
                Thread.sleep(forTimeInterval: 0.7)
            }
        }
        waitPlaying(app, cameras, first: 20)
        mark("grid-full")
        Thread.sleep(forTimeInterval: 1.5)
        chrome(app, false, tapOn: cameras[0])
        mark("grid-clean")
        Thread.sleep(forTimeInterval: 2.5)

        // Beat 2: pinch into the puppies, hold, zoom out.
        mark("zoom-start")
        tile(app, "puppies").pinch(withScale: 2.6, velocity: 1.2)
        Thread.sleep(forTimeInterval: 2.5)
        tile(app, "garden").pinch(withScale: 2.2, velocity: 1.2)
        Thread.sleep(forTimeInterval: 2.5)
        mark("zoom-end")

        // Beat 3: motion view on the kennel, through every mode.
        mark("motion-start")
        for _ in 0..<3 {
            cycleMotion(app, "kennel", times: 1)
            Thread.sleep(forTimeInterval: 2.6)
        }
        cycleMotion(app, "kennel", times: 1)   // back to off
        mark("motion-end")
        chrome(app, false, tapOn: "waterhole")
        Thread.sleep(forTimeInterval: 1)

        // Beat 4: go home, the whole grid floats in Picture in Picture.
        mark("pip-start")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        mark("pip-end")
        app.activate()
        Thread.sleep(forTimeInterval: 2.5)
        mark("end")
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
    }

    // MARK: - Apple Watch relay

    /// Sends cameras to the paired Watch simulator, pausing on each so the workflow's
    /// Watch screenshot loop catches it.
    func testWatchRelay() {
        let app = launch(streams: cameras)
        XCUIDevice.shared.orientation = .portrait
        waitPlaying(app, cameras)
        Thread.sleep(forTimeInterval: 6)   // Watch list fills in
        mark("watch-list")
        snap("watch-phone-grid")

        // Zoom the garden tile on the bird feeder before sending, so the Watch gets
        // the same view.
        let sends: [(String, CGFloat)] = [("puppies", 1), ("waterhole", 1), ("garden", 2.2), ("kennel", 1)]
        for (name, zoom) in sends {
            let t = tile(app, name)
            guard t.exists else { continue }
            if zoom > 1 { t.pinch(withScale: zoom, velocity: 1.5); Thread.sleep(forTimeInterval: 1.5) }
            let send = app.otherElements["Stream: \(label(name))"].buttons["Send to Apple Watch"]
            chrome(app, true, tapOn: name)
            if send.waitForExistence(timeout: 5) {
                send.tap()
                mark("watch-\(name)")
                snap("watch-phone-\(name)")
                Thread.sleep(forTimeInterval: 10)
            } else {
                mark("watch-\(name)-nobutton")
            }
        }
        mark("end")
        app.terminate()
    }
}
