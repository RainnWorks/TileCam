# TileCam App Store marketing

Everything for the TileCam 1.0 product page: copy, screenshots, app previews, and the
tools that make them from the real app.

| Folder | What |
|---|---|
| [`copy.md`](copy.md), [`copy/`](copy/) | Name, subtitle, promotional text, description, keywords, What's New, Watch Unlock text. One file per field in `copy/`. |
| `screenshots/iphone-6.9/` | iPhone 6.9" screenshots, 1320 x 2868 |
| `screenshots/ipad-13/` | iPad 13" screenshots, 2752 x 2064 (landscape) |
| `screenshots/watch-ultra/` | Apple Watch screenshots, 422 x 514 (Ultra 3) |
| `previews/` | App previews (iPhone 886 x 1920, iPad 1600 x 1200) and their poster frames |
| [`capture/`](capture/) | Script the capture workflow runs on a GitHub macOS runner |
| [`design/`](design/) | Screenshot story (`shots.json`), layouts (`build.py`) and renderer |
| [`preview/`](preview/) | Preview editor: cuts, captions, encode to Apple's spec |
| [`review/`](review/) | Builds the one-page review (copy, screenshots, playable previews) |

## Rules

- **Only the public demo server** (`tilecam-demo.thenairn.com`) appears in any image or
  video. Never a home camera.
- **Tiles are zoomed to fill**, the way a user gets by pinching. The app plays each tile with
  aspect fit; the capture test measures each tile and launches with the saved zoom
  (`streamViewStates`) that fills it. The app itself is unchanged.
- **Picture in Picture is not shown.** It cannot start in the simulator, so it is in the
  copy only.
- **No prices, no other companies' logos** in screenshots. Camera brands appear only in the
  description text.
- **Nothing is uploaded to App Store Connect from here** without the owner's go.

## How to remake everything

1. **Capture.** Push a change under `marketing/appstore/capture/` or to
   `TileCamUITests/AppStoreCaptureTests.swift`, or run the **App Store capture** workflow.
   It builds the app for the simulator (no signing, no secrets) and runs one job per line
   of `capture/targets.txt`: iPhone 17 Pro Max and iPad Pro 13-inch (Apple Silicon runners,
   one UI test per scene, plus the preview recording), and Apple Watch Ultra 3 (Intel
   runner). `capture/scenes.txt` can limit a run to some tests. Each job uploads an
   artifact with raw screenshots, the preview screen recording and the beat marks.

   The Watch is shot without an iPhone: WatchConnectivity between simulators is
   unreliable, so the Watch app runs its DEBUG-only demo feed (`-uiTestDemoFeed YES`,
   `TileCamWatch/Services/DemoFeed.swift`), which reads the demo server directly and
   crops frames the way the iPhone does. The iPhone tests use the DEBUG-only
   `-uiTestKeepControls YES` so the controls do not hide while the simulator looks for a
   button. CI checks that Release builds contain neither.
2. **Download** the artifacts into one folder:
   `gh run download <run id> -D raw/` (gives `raw/capture-iphone`, `raw/capture-ipad`,
   `raw/capture-watch`), then lay them out as `raw/iphone`, `raw/ipad`, `raw/watch` with
   `python3 design/collect.py raw`.
3. **Screenshots:** `design/render.sh raw out/screens` builds a page per shot from
   `shots.json` and renders it with headless Chromium (Docker image
   `ghcr.io/browserless/chromium`), then flattens to opaque PNG.
4. **Previews:** `preview/make.sh raw out/previews` renders the captions, cuts each
   recording at the beat marks, and encodes H.264 High 4.0, 30 fps, 10 Mbps, with a silent
   stereo AAC track (App Store Connect expects an audio track).
5. **Review page:** `python3 review/build_page.py . review.html`.

Type is Inter (SIL Open Font License, `design/fonts/LICENSE.txt`). Colours follow the
app: black glass, white text with opacity for hierarchy, green for live, cyan for motion.
No music: previews play muted on the store, and a silent track avoids licensing.
