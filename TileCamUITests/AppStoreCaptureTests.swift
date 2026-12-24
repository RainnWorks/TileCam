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

    /// The demo server's six clips, in grid order. Each role below names the clip
    /// used for one story beat, so a clip swap only touches this block.
    private var cameras = ["garden", "porch", "rabbits", "driveway", "barn", "night_street"]
    private var four = ["porch", "rabbits", "garden", "driveway"]
    private var two = ["garden", "barn"]
    private var motionCam = "rabbits"        // motion view
    private var singleCam = "rabbits"        // full screen zoom
    private var deepZoom: [String: CGFloat] = ["rabbits": 1.8, "garden": 2.4]
    private var pinchCam = "driveway"        // preview: a real pinch from fit to fill
    private var closerCam = "rabbits"        // preview: then pinch in closer
    private var watchSends = ["porch", "rabbits", "garden", "driveway"]

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(env["TILECAM_APPSTORE_CAPTURE"] == "1",
                          "App Store capture runs only from the capture workflow")
        continueAfterFailure = true
        remapToServer()
    }

    /// If the server's clips are not the ones named above (say, mid clip swap), map
    /// each role onto the server's clips in order, so the pipeline still runs.
    private func remapToServer() {
        let base = env["TILECAM_TEST_SERVER"] ?? Self.demoServer
        guard let url = URL(string: "\(base)/api/streams"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let have = json.keys.sorted()
        guard !Set(cameras).isSubset(of: Set(have)), have.count >= cameras.count else { return }
        var map: [String: String] = [:]
        for (i, name) in cameras.enumerated() { map[name] = have[i] }
        let m = { (n: String) in map[n] ?? n }
        print("remapping clips: \(map)")
        cameras = cameras.map(m); four = four.map(m); two = two.map(m)
        motionCam = m(motionCam); singleCam = m(singleCam); pinchCam = m(pinchCam); closerCam = m(closerCam)
        watchSends = watchSends.map(m)
        deepZoom = Dictionary(uniqueKeysWithValues: deepZoom.map { (m($0.key), $0.value) })
        subject = Dictionary(uniqueKeysWithValues: subject.map { (m($0.key), $0.value) })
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

    /// The app plays each tile with aspect fit, so a tile whose shape differs from
    /// its video shows bars until you pinch in. These shots show each tile zoomed
    /// just enough to fill, as a user gets by pinching. The video's shape comes from
    /// a go2rtc snapshot of the stream (16:9 if that fails).
    private func videoAspect(_ name: String) -> CGFloat {
        if let cached = aspects[name] { return cached }
        var aspect: CGFloat = 16.0 / 9.0
        let base = env["TILECAM_TEST_SERVER"] ?? Self.demoServer
        if let url = URL(string: "\(base)/api/frame.jpeg?src=\(name)"),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data), image.size.height > 0 {
            aspect = image.size.width / image.size.height
        }
        aspects[name] = aspect
        return aspect
    }
    private var aspects: [String: CGFloat] = [:]

    /// Launches with every tile zoomed to fill (plus `extraZoom` on top, centred on
    /// `focus`), except the names in `unzoomed`. The app saves a pinch as
    /// `streamViewStates` (JSON in UserDefaults, see LayoutStore); here the same
    /// value goes in as a launch argument. Tile sizes are measured on a first launch
    /// at 1x, so the zoom is right for this device, orientation and grid.
    private func launchFilled(
        streams: [String],
        focus: [String: (x: CGFloat, y: CGFloat)] = [:],
        extraZoom: [String: CGFloat] = [:],
        unzoomed: Set<String> = []
    ) -> XCUIApplication {
        let states = measureFill(streams: streams, focus: focus, extraZoom: extraZoom, unzoomed: unzoomed)
        let app = launch(streams: streams, extra: ["-streamViewStates", statesArg(states)])
        orient()
        if !waitPlaying(app, streams) { unstick(app, streams) }
        return app
    }

    /// On the simulator the first tile after launch sometimes never connects.
    /// Removing it and adding it back (two taps on its name) reconnects it, the same
    /// as a user would. It moves to the end of the grid.
    private func unstick(_ app: XCUIApplication, _ names: [String]) {
        for name in names where !tile(app, name).exists {
            print("unsticking \(name)")
            chrome(app, true, tapOn: names.first { $0 != name } ?? name)
            // Looking up an element takes seconds while tiles play, long enough for
            // the name bar to hide again. Read the position once, then tap there.
            let token = app.buttons[label(name)]
            guard token.waitForExistence(timeout: 5) else { continue }
            let at = CGPoint(x: token.frame.midX, y: token.frame.midY)
            tapPoint(app, at)                       // remove (keeps the bar up)
            Thread.sleep(forTimeInterval: 1.5)
            tapPoint(app, at)                       // add back
            _ = tile(app, name).waitForExistence(timeout: 25)
        }
        chrome(app, false, tapOn: names.first ?? "")
    }

    /// Taps a screen point without looking up an element.
    private func tapPoint(_ app: XCUIApplication, _ p: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)).tap()
    }

    /// Launches at 1x, measures each tile and returns the zoom and pan that make it
    /// fill (times `extraZoom`, centred on `focus`, a point in the video from 0 to 1).
    private func measureFill(
        streams: [String],
        focus: [String: (x: CGFloat, y: CGFloat)] = [:],
        extraZoom: [String: CGFloat] = [:],
        unzoomed: Set<String> = []
    ) -> [String: [String: Double]] {
        let app = launch(streams: streams, extra: ["-streamViewStates", "<7b7d>"])  // "{}"
        orient()
        waitPlaying(app, streams)
        Thread.sleep(forTimeInterval: 1)
        var states: [String: [String: Double]] = [:]
        for name in streams where !unzoomed.contains(name) {
            // The tile container exists even while a tile is still connecting.
            let box = app.otherElements["Stream: \(label(name))"]
            guard box.exists else { print("no tile for \(name)"); continue }
            let f = box.frame
            guard f.width > 0, f.height > 0 else { continue }
            let r = f.width / f.height
            let va = videoAspect(name)
            let fill = (r < va ? va / r : r / va) * 1.02
            let z = fill * (extraZoom[name] ?? 1)
            // Focus is a point in the video; aspect fit puts the video in a band of
            // the tile, so move it into tile coordinates.
            var fx = focus[name]?.x ?? 0.5, fy = focus[name]?.y ?? 0.5
            if r < va { fy = 0.5 + (fy - 0.5) * (f.width / va) / f.height }
            else { fx = 0.5 + (fx - 0.5) * (f.height * va) / f.width }
            // Scale anchors at the top left: content point p shows at p*z + t.
            var tx = f.width / 2 - fx * f.width * z
            var ty = f.height / 2 - fy * f.height * z
            tx = min(max(tx, -f.width * (z - 1)), 0)
            ty = min(max(ty, -f.height * (z - 1)), 0)
            states[name] = ["zoom": Double(z), "panX": Double(tx), "panY": Double(ty)]
        }
        print("fill states: \(states)")
        return states
    }

    /// A property-list data literal, which is how a launch argument carries Data.
    private func statesArg(_ states: [String: [String: Double]]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: states)
        return "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
    }

    /// Where each clip's subject sits, as a point in the video (0 to 1).
    private var subject: [String: (x: CGFloat, y: CGFloat)] = [
        "garden": (0.48, 0.50), "porch": (0.45, 0.50), "rabbits": (0.66, 0.42),
        "driveway": (0.32, 0.55), "barn": (0.52, 0.62), "night_street": (0.55, 0.62),
    ]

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
        // 1. The grid: six cameras, each zoomed to fill its tile.
        var app = launchFilled(streams: cameras, focus: subject)
        Thread.sleep(forTimeInterval: 4)
        snap("01-grid-chrome")
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("01-grid-clean")

        // 2. Zoom: two tiles pinched in close on their subject, the rest filled.
        app = launchFilled(streams: cameras, focus: subject,
                           extraZoom: deepZoom)
        Thread.sleep(forTimeInterval: 3)
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("02-zoom-grid")
        chrome(app, true, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 0.8)
        snap("02-zoom-grid-chrome")

        // 2b. One camera full screen, zoomed onto its subject.
        app = launchFilled(streams: [singleCam], focus: subject, extraZoom: [singleCam: 1.3])
        Thread.sleep(forTimeInterval: 2)
        chrome(app, false, tapOn: singleCam)
        Thread.sleep(forTimeInterval: 1)
        snap("02-single-zoom")

        // 2c. Before and after: the same grid at 1x (aspect fit) for the zoom story.
        app = launch(streams: cameras, extra: ["-streamViewStates", "<7b7d>"])
        orient()
        if !waitPlaying(app, cameras) { unstick(app, cameras) }
        Thread.sleep(forTimeInterval: 2)
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("02-grid-1x")

        // 3. Motion view, every mode, on a four-camera grid.
        app = launchFilled(streams: four, focus: subject)
        Thread.sleep(forTimeInterval: 2)
        for mode in ["breathing", "flow", "heatmap"] {
            // Each tap moves on one mode: off, Breathing, Motion Flow, Heat Map.
            if cycleMotion(app, motionCam, times: 1) {
                Thread.sleep(forTimeInterval: 4)
                snap("03-motion-\(mode)-chrome")
                chrome(app, false, tapOn: four[0])
                Thread.sleep(forTimeInterval: 2)
                snap("03-motion-\(mode)")
            }
        }

        // 3b. Live audio: the porch and garden clips have sound. The waveform on each
        // tile shows the level; long press mutes one.
        app = launchFilled(streams: four, focus: subject)
        Thread.sleep(forTimeInterval: 4)
        chrome(app, false, tapOn: four[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("06-audio")

        // 4. Picture in Picture: leave the app with four cameras playing.
        app = launchFilled(streams: four, focus: subject)
        Thread.sleep(forTimeInterval: 3)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        snap("04-pip-home")
        app.activate()
        Thread.sleep(forTimeInterval: 2)

        // 5. Two cameras (a spare layout for the story).
        app = launchFilled(streams: two, focus: subject)
        Thread.sleep(forTimeInterval: 3)
        chrome(app, false, tapOn: two[0])
        Thread.sleep(forTimeInterval: 1)
        snap("05-two")

        // 6-8. Panels over the filled six-camera grid.
        app = launchFilled(streams: cameras, focus: subject)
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

        let watchSettings = app.buttons["watch-settings-button"]
        chrome(app, true, tapOn: cameras[0])
        if watchSettings.waitForExistence(timeout: 5) {
            watchSettings.tap()
            Thread.sleep(forTimeInterval: 2)
            snap("07-watch-settings")
            app.buttons["Close"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
        }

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
        // Measure the six-camera grid (this also warms the server, so tiles connect
        // quickly on camera). Every tile starts filled except `pinchCam`, which the
        // preview pinches from fit to fill for real.
        let states = measureFill(streams: cameras, focus: subject, unzoomed: [pinchCam])
        let app = launch(streams: [], extra: ["-streamViewStates", statesArg(states)])
        orient()
        let firstToken = app.buttons[label(cameras[0])]
        _ = firstToken.waitForExistence(timeout: 15)
        // Take the first connection after launch (the one that can stick) off
        // camera: add the last clip, let it connect, remove it.
        let warm = app.buttons[label(cameras.last!)]
        if warm.waitForExistence(timeout: 5) {
            let at = CGPoint(x: warm.frame.midX, y: warm.frame.midY)
            tapPoint(app, at)
            _ = tile(app, cameras.last!).waitForExistence(timeout: 30)
            chrome(app, true, tapOn: cameras.last!)
            tapPoint(app, at)
        }
        Thread.sleep(forTimeInterval: 2.5)

        // Beat 1: tap names, tiles fill the grid one by one. Read where each name
        // sits while the app is idle, then tap by position at an even pace.
        var spots: [CGPoint] = []
        for name in cameras {
            let token = app.buttons[label(name)]
            if token.waitForExistence(timeout: 5) {
                spots.append(CGPoint(x: token.frame.midX, y: token.frame.midY))
            }
        }
        mark("grid-start")
        for p in spots {
            tapPoint(app, p)
            Thread.sleep(forTimeInterval: 0.7)
        }
        if !waitPlaying(app, cameras, first: 20) { unstick(app, cameras) }
        mark("grid-full")
        Thread.sleep(forTimeInterval: 1.5)
        chrome(app, false, tapOn: cameras[0])
        mark("grid-clean")
        Thread.sleep(forTimeInterval: 2.5)

        // Beat 2: a real pinch takes one tile from fit to fill, then another tile
        // zooms in closer.
        mark("zoom-start")
        // Marks go right after each gesture: finding the element can take seconds
        // when six tiles are playing, the gesture itself about one.
        if tile(app, pinchCam).exists { tile(app, pinchCam).pinch(withScale: 2.4, velocity: 1.0) }
        mark("pinch1")
        Thread.sleep(forTimeInterval: 2.4)
        if tile(app, closerCam).exists { tile(app, closerCam).pinch(withScale: 2.4, velocity: 1.0) }
        mark("pinch2")
        Thread.sleep(forTimeInterval: 2.6)
        mark("zoom-end")

        // Beat 3: motion view, through every mode.
        mark("motion-start")
        for i in 1...3 {
            cycleMotion(app, motionCam, times: 1)
            mark("motion\(i)")
            Thread.sleep(forTimeInterval: 2.6)
        }
        cycleMotion(app, motionCam, times: 1)   // back to off
        mark("motion-end")
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1)

        // Picture in Picture does not start in the simulator, so the preview ends on
        // the calm grid instead.
        Thread.sleep(forTimeInterval: 3)
        mark("end")
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
    }

    // MARK: - Apple Watch relay

    /// Sends cameras to the paired Watch simulator, pausing on each so the workflow's
    /// Watch screenshot loop catches it. Each camera gets its own launch with one
    /// tile: with several tiles playing, the simulator answers UI lookups too slowly.
    func testWatchRelay() {
        // The Watch's camera list: four cameras on the iPhone, no lookups needed.
        var app = launch(streams: four)
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 25)
        mark("watch-list")
        Thread.sleep(forTimeInterval: 8)

        for name in watchSends {
            app = launchFilled(streams: [name], focus: subject,
                               extraZoom: name == watchSends[2] ? [name: 1.6] : [:])
            Thread.sleep(forTimeInterval: 2)
            let send = app.buttons["Send to Apple Watch"]
            chrome(app, true, tapOn: name)
            if send.waitForExistence(timeout: 8) {
                send.tap()
                mark("watch-\(name)")
                snap("watch-phone-\(name)")
                Thread.sleep(forTimeInterval: 12)
            } else {
                mark("watch-\(name)-nobutton")
            }
        }
        mark("end")
        app.terminate()
    }
}
