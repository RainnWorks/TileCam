import XCTest

/// App Store capture driver (NOT a pass/fail test). Drives the real app against the
/// public demo go2rtc server and saves the raw frames and timing marks that
/// `marketing/appstore/` turns into screenshots and app previews.
///
/// Skipped unless the runner sets `TILECAM_APPSTORE_CAPTURE=1`, so it never runs in
/// normal test suites. Run by `.github/workflows/appstore-capture.yml`:
///   - `testScreenA_Grid` ... `testScreenF_Panels` save one screenshot per story
///     beat as an xcresult attachment, one scene per test.
///   - `testPreview` plays the preview storyboard while the workflow records the
///     simulator screen; it writes `mark <name> <unix time>` lines to
///     `TILECAM_CAPTURE_MARKS` so the edit can find each beat.
///   - The Watch screens come from the Watch app's debug-only demo feed
///     (capture.sh), not from a test.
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
            // Controls stay up until a tap hides them: with tiles playing, finding a
            // button can take longer than the app's 4 second auto-hide.
            "-uiTestKeepControls", "YES",
        ] + extra
        // The app ignores an empty -uiTestStreams and restores the last selection.
        // An empty array in the argument domain really starts with no cameras.
        if streams.isEmpty { app.launchArguments += ["-selectedStreamNames", "()"] }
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
        unzoomed: Set<String> = [],
        extra: [String] = []
    ) -> XCUIApplication {
        let states = measureFill(streams: streams, focus: focus, extraZoom: extraZoom, unzoomed: unzoomed)
        let app = launch(streams: streams, extra: ["-streamViewStates", statesArg(states)] + extra)
        orient()
        _ = waitPlaying(app, streams)
        return app
    }

    /// Where an element sits, or nil if it has gone. Reading `.frame` on an element
    /// that just hid (the name bar auto-hides) fails the whole test; a snapshot
    /// only throws.
    private func center(_ e: XCUIElement) -> CGPoint? {
        guard let f = (try? e.snapshot())?.frame, f.width > 0 else { return nil }
        return CGPoint(x: f.midX, y: f.midY)
    }

    /// Pinches a playing tile open, if it is on screen with a usable frame (a tile
    /// mid-layout can report an infinite one, which XCUITest turns into a crash).
    /// Pinches on the tile's cell, not the zoomed video inside it (which can reach
    /// off screen, where XCUITest cannot compute a hit point).
    private func pinch(_ app: XCUIApplication, _ name: String) {
        let cell = app.otherElements["Stream: \(label(name))"]
        let screen = app.frame
        guard tile(app, name).exists, let f = (try? cell.snapshot())?.frame,
              f.width.isFinite, f.height.isFinite, f.width > 10, f.height > 10,
              screen.isEmpty || screen.contains(CGPoint(x: f.midX, y: f.midY)) else { return }
        cell.pinch(withScale: 2.4, velocity: 1.0)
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
            guard box.exists, let f = (try? box.snapshot())?.frame else { print("no tile for \(name)"); continue }
            guard f.width > 0, f.height > 0 else { continue }
            let r = f.width / f.height
            let va = videoAspect(name)
            // A little over the exact fill, so rounding never leaves a hairline edge.
            let fill = (r < va ? va / r : r / va) * 1.08
            let z = fill * (extraZoom[name] ?? 1)
            // Focus is a point in the video; aspect fit puts the video in a band of
            // the tile, so move it into tile coordinates.
            var fx = focus[name]?.x ?? 0.5, fy = focus[name]?.y ?? 0.5
            if r < va { fy = 0.5 + (fy - 0.5) * (f.width / va) / f.height }
            else { fx = 0.5 + (fx - 0.5) * (f.height * va) / f.width }
            // Scale anchors at the top left: content point p shows at p*z + t.
            var tx = f.width / 2 - fx * f.width * z
            var ty = f.height / 2 - fy * f.height * z
            // Keep the video itself over the whole tile, not just the tile's view:
            // aspect fit leaves the video in a band, so clamp to that band's edges.
            let bw = r > va ? f.height * va : f.width
            let bh = r < va ? f.width / va : f.height
            let (left, right) = ((f.width - bw) / 2, (f.width + bw) / 2)
            let (top, bottom) = ((f.height - bh) / 2, (f.height + bh) / 2)
            tx = min(max(tx, f.width - right * z), -left * z)
            ty = min(max(ty, f.height - bottom * z), -top * z)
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
        // Tap the middle of the tile's cell by position: the zoomed video inside
        // can reach off screen, and XCUITest cannot hit an element there.
        if let p = center(app.otherElements["Stream: \(label(name))"]) { tapPoint(app, p) } else {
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

    /// Taps a tile's motion button until its label shows `mode`.
    /// - The label sits on a container as big as the tile, so tapping that element
    ///   hits the middle of the tile. Tap the button itself, in the tile's top right
    ///   corner (its padding depends on the safe area, so try a few heights).
    /// - The button exists only while the controls show, so it doubles as the check
    ///   for that; `chrome()`'s probe can misread while tiles play.
    private func setMotion(_ app: XCUIApplication, _ name: String, to mode: String) -> Bool {
        let cell = app.otherElements["Stream: \(label(name))"]
        let state = cell.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Motion visualization'")).firstMatch
        guard let f = (try? cell.snapshot())?.frame, f.width > 80 else { return false }
        let spots = [CGPoint(x: f.maxX - 30, y: f.minY + 30), CGPoint(x: f.maxX - 30, y: f.minY + 52),
                     CGPoint(x: f.maxX - 34, y: f.minY + 74), CGPoint(x: f.maxX - 34, y: f.minY + 96)]
        var i = 0
        for _ in 0..<12 {
            if !state.waitForExistence(timeout: 3) {
                tapPoint(app, CGPoint(x: f.midX, y: f.midY))   // show the controls
                Thread.sleep(forTimeInterval: 1)
                continue
            }
            if state.label.hasSuffix(mode) { return true }
            tapPoint(app, spots[i % spots.count])
            Thread.sleep(forTimeInterval: 1)
            // A hit changes the mode and the controls stay; a miss hides them.
            if !state.exists { i += 1 }
        }
        return state.exists && state.label.hasSuffix(mode)
    }

    // MARK: - Screenshots

    // One test per scene: a failed lookup or launch in one scene ends only that
    // test, and the next starts fresh. capture.sh runs each on its own.

    /// 1. The grid: six cameras, each zoomed to fill its tile.
    func testScreenA_Grid() {
        let app = launchFilled(streams: cameras, focus: subject)
        Thread.sleep(forTimeInterval: 4)
        snap("01-grid-chrome")
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("01-grid-clean")
    }

    /// 2. Zoom: two tiles pinched in close on their subject, the rest filled.
    func testScreenB_ZoomGrid() {
        let app = launchFilled(streams: cameras, focus: subject, extraZoom: deepZoom)
        Thread.sleep(forTimeInterval: 3)
        chrome(app, false, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("02-zoom-grid")
        chrome(app, true, tapOn: cameras[0])
        Thread.sleep(forTimeInterval: 0.8)
        snap("02-zoom-grid-chrome")
    }

    /// 2b. One camera full screen, zoomed onto its subject.
    func testScreenC_SingleZoom() {
        let app = launchFilled(streams: [singleCam], focus: subject, extraZoom: [singleCam: 1.3])
        Thread.sleep(forTimeInterval: 2)
        chrome(app, false, tapOn: singleCam)
        Thread.sleep(forTimeInterval: 1)
        snap("02-single-zoom")
    }

    /// 3. Motion view, every mode, on a four-camera grid.
    func testScreenD_Motion() {
        // The moving camera goes in the bottom row (see setMotion).
        let order = [four[0], four[2], motionCam, four[3]].filter { four.contains($0) }
        let streams = order.count == 4 && Set(order) == Set(four) ? order : four
        let app = launchFilled(streams: streams, focus: subject)
        Thread.sleep(forTimeInterval: 2)
        // Breathing tints moving parts in cyan, the one that reads in a still.
        // Step the mode until the button says so (each tap: Off, Breathing,
        // Motion Flow, Heat Map), rather than counting taps.
        if setMotion(app, motionCam, to: "Breathing") {
            Thread.sleep(forTimeInterval: 5)
            snap("03-motion-breathing-chrome")
            // Hide the controls: tap the middle of another tile.
            if let p = center(app.otherElements["Stream: \(label(streams[0]))"]) { tapPoint(app, p) }
            Thread.sleep(forTimeInterval: 2)
            snap("03-motion-breathing")
        }
    }

    /// 3b. Live audio: the porch and garden clips have sound. The waveform on each
    /// tile shows the level; long press mutes one.
    func testScreenE_Audio() {
        let app = launchFilled(streams: four, focus: subject)
        Thread.sleep(forTimeInterval: 4)
        chrome(app, false, tapOn: four[0])
        Thread.sleep(forTimeInterval: 1.5)
        snap("06-audio")
    }

    /// 6-8. Panels over the filled six-camera grid.
    func testScreenF_Panels() {
        let app = launchFilled(streams: cameras, focus: subject)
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
        // Beat 1: tap names, tiles fill the grid one by one. The name bar moves
        // once the first camera is on, so read the rest of the names after that,
        // then tap by position at an even pace.
        let firstToken = app.buttons[label(cameras[0])]
        _ = firstToken.waitForExistence(timeout: 15)
        let firstAt = center(firstToken)
        mark("grid-start")
        if let p = firstAt { tapPoint(app, p) } else { firstToken.tap() }
        Thread.sleep(forTimeInterval: 0.7)
        var spots: [CGPoint] = []
        for name in cameras.dropFirst() {
            let token = app.buttons[label(name)]
            if token.waitForExistence(timeout: 5), let at = center(token) { spots.append(at) }
        }
        for p in spots {
            tapPoint(app, p)
            Thread.sleep(forTimeInterval: 0.7)
        }
        _ = waitPlaying(app, cameras, first: 20)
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
        pinch(app, pinchCam)
        mark("pinch1")
        Thread.sleep(forTimeInterval: 2.4)
        pinch(app, closerCam)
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

        // Picture in Picture does not start in the simulator, so the preview ends on
        // the calm grid instead.
        Thread.sleep(forTimeInterval: 4)
        mark("end")
        Thread.sleep(forTimeInterval: 2)
    }
}
