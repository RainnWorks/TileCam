#if DEBUG
import Foundation
import UIKit

/// Screenshot demo feed. DEBUG builds only, and only when launched with
/// `-uiTestDemoFeed YES`, the same way the iPhone app takes its `-uiTest*` and
/// `streamViewStates` launch arguments.
///
/// The Watch normally gets its camera list and frames from the iPhone over
/// WatchConnectivity, which is unreliable between simulators. For App Store
/// screenshots this feeds the real Watch screens straight from the public demo
/// server instead, cropping each frame to the viewport the way the iPhone does.
/// It talks to `tilecam-demo.thenairn.com` only, whatever server the user set.
///
/// Launch arguments:
///   -uiTestDemoFeed YES            turn the feed on (required)
///   -uiTestDemoOnPhone a,b         names shown under "On iPhone"
///   -uiTestDemoCamera name         open this camera, as if sent from the iPhone
///   -uiTestDemoZoom 2.0            its zoom (1 = whole picture)
///   -uiTestDemoCenterX 0.5         its centre, 0 to 1
///   -uiTestDemoCenterY 0.5
extension WatchSessionManager {
    static let demoFeedHost = "tilecam-demo.thenairn.com"

    static var isDemoFeedOn: Bool {
        UserDefaults.standard.bool(forKey: "uiTestDemoFeed")
    }

    private static func demoURL(_ path: String, _ query: [URLQueryItem] = []) -> URL? {
        var c = URLComponents()
        c.scheme = "https"
        c.host = demoFeedHost
        c.path = path
        c.queryItems = query.isEmpty ? nil : query
        return c.url
    }

    /// Fills the camera list from the demo server and, if asked, opens a camera.
    func startDemoFeed() {
        let defaults = UserDefaults.standard
        isPhoneReachable = true
        Task { @MainActor in
            guard let url = Self.demoURL("/api/streams"),
                  let reply = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any]
            else { return }
            let names = json.keys.sorted()
            let onPhone = (defaults.string(forKey: "uiTestDemoOnPhone") ?? "")
                .split(separator: ",").map(String.init).filter(names.contains)
            self.phoneActiveStreams = onPhone.map {
                PhoneActiveStream(name: $0, zoom: 1, centerX: 0.5, centerY: 0.5)
            }
            self.availableStreams = names

            if let camera = defaults.string(forKey: "uiTestDemoCamera"), names.contains(camera) {
                // Let the list appear first, so the push animates like a real send.
                try? await Task.sleep(for: .milliseconds(800))
                // Launch argument values arrive as strings; double(forKey:) parses them.
                func number(_ key: String, _ fallback: Double) -> CGFloat {
                    CGFloat(defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key))
                }
                self.pushedCamera = PushedCamera(
                    streamName: camera,
                    zoom: number("uiTestDemoZoom", 1),
                    centerX: number("uiTestDemoCenterX", 0.5),
                    centerY: number("uiTestDemoCenterY", 0.5))
            }
        }
    }

    /// Polls the demo server for frames of one camera, cropped to the viewport.
    func demoSubscribe(streamName: String, zoom: CGFloat, centerX: CGFloat, centerY: CGFloat) {
        demoViewport = (zoom, centerX, centerY)
        demoTask?.cancel()
        demoTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self,
                      let url = Self.demoURL("/api/frame.jpeg", [URLQueryItem(name: "src", value: streamName)])
                else { return }
                if let reply = try? await URLSession.shared.data(from: url),
                   let image = UIImage(data: reply.0),
                   self.subscribedStream == streamName {
                    self.latestSnapshot = Self.demoCrop(image, viewport: self.demoViewport)
                    self.lastFrameTime = Date()
                    self.isSubscribing = false
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stopDemoFeed() {
        demoTask?.cancel()
        demoTask = nil
    }

    /// Same crop as the iPhone's `PhoneSessionManager.cropFrame`.
    private static func demoCrop(_ image: UIImage, viewport: (CGFloat, CGFloat, CGFloat)) -> UIImage {
        let (zoom, cx, cy) = viewport
        guard zoom > 1.01, let cg = image.cgImage else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let cw = w / zoom, ch = h / zoom
        let x = min(max(cx * w - cw / 2, 0), w - cw)
        let y = min(max(cy * h - ch / 2, 0), h - ch)
        guard let cropped = cg.cropping(to: CGRect(x: x, y: y, width: cw, height: ch)) else { return image }
        return UIImage(cgImage: cropped)
    }
}
#endif
