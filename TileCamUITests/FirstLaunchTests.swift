import XCTest

/// Cold launch with cameras already saved: every tile, the first one included,
/// must reach the video-playing state on its own. Guards the bug where the first
/// tile in the grid sat on its spinner forever after launch.
///
/// Runs against the server in `TILECAM_TEST_SERVER` (CI uses the public demo
/// server) with the cameras in `TILECAM_FIRST_LAUNCH_STREAMS`.
final class FirstLaunchTests: TileCamUITestCase {

    private var streams: [String] {
        let env = ProcessInfo.processInfo.environment["TILECAM_FIRST_LAUNCH_STREAMS"]
            ?? "garden,porch,driveway,barn"
        return env.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// How long a tile may take to play after launch. Long enough for one or two
    /// automatic retries, far shorter than the stuck state (minutes).
    private static let playTimeout: TimeInterval = 60

    func testEveryTileReachesPlayingOnColdLaunch() {
        // Two cold launches: the first seeds the saved cameras, the second starts
        // from them like a normal app open.
        for round in 1...2 {
            let app = makeApp(streams: streams)
            app.launch()
            assertAllPlaying(app, round: round)
            app.terminate()
        }
    }

    private func assertAllPlaying(_ app: XCUIApplication, round: Int) {
        let deadline = Date().addingTimeInterval(Self.playTimeout)
        var missing = streams
        while !missing.isEmpty, Date() < deadline {
            missing = missing.filter { !app.otherElements["tile-\($0)-playing"].exists }
            if !missing.isEmpty { Thread.sleep(forTimeInterval: 1) }
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "launch \(round)"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(
            missing.isEmpty,
            "Launch \(round): \(missing.joined(separator: ", ")) never reached playing within \(Int(Self.playTimeout))s (grid order: \(streams.joined(separator: ", ")))"
        )
    }
}
