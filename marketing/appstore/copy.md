# TileCam App Store copy (v1.0, en-US)

Final text for each field lives in [`copy/`](copy/), one file per field, ready to paste or
to drop into `fastlane/metadata/en-US/` once approved. This page has the options, the
reasons, and the character counts.

## Who it is for

1. **Self-hosters** who already run go2rtc, Frigate or Home Assistant and want one good
   Apple app to watch every camera. They know the words go2rtc, RTSP, ONVIF and WebRTC.
2. **Privacy-minded camera owners and parents** who block their cheap cameras from the
   internet and use an old iPad or iPhone as a camera wall or baby monitor.

What they want to hear first: it shows all my cameras at once, it looks good, and my video
stays at home. What saves us from bad reviews: saying plainly, early, that it needs a go2rtc
server. Every Frigate client on the store (Viewu, Kapal, CrowsEye, Lumen, FalconView) leads
with "for Frigate"; TileCam's edge is that it works with plain go2rtc too, and it adds the
things they lack: motion view, the whole grid in Picture in Picture, and the Watch.

Rules followed: Apple's product page guidance (name and subtitle carry the search weight,
the first three lines of the description and the first three screenshots do the selling,
previews play muted so nothing depends on sound), no prices in screenshots, no claims the
app cannot back (no "two-way audio", no "sync", no Mac in v1.0), no em dashes.

## App name (30 max)

| | Text | Chars |
|---|---|---|
| **Recommended** | `TileCam: Camera Grid` | 20 |
| Keep current | `TileCam · Camera Wall` | 21 |

"Camera grid" says what it does and is a phrase people search. "Camera wall" is nicer
but rarer in search.

## Subtitle (30 max)

| | Text | Chars |
|---|---|---|
| **A, recommended** | `Live camera grid for go2rtc` | 27 |
| B | `All your cameras, one grid` | 26 |

A tells self-hosters at once that it is for them, and tells everyone else before they
download that it needs a go2rtc server. It also makes "go2rtc" a search term without
spending keyword space. B is warmer and broader, but invites downloads from people who
cannot use the app. If the name stays "Camera Grid", A's "camera grid" repeats it; then use
`Private viewer for go2rtc` (25).

## Description, first line (two options)

The first lines show before "more". Everything else is the same for both.

- **A, recommended:** `Every camera you own, live in one calm grid. On iPhone, iPad and Apple Watch.`
- **B:** `Turn your go2rtc server into one live grid of every camera you own.`

Second paragraph, both options: `TileCam connects to your own go2rtc server and shows all
your cameras at once. Pinch any tile to frame it your way. No cloud, no account, no
subscription: video goes straight from your server to your screen.`

Full description: [`copy/description.txt`](copy/description.txt) (3,123 of 4,000).
Sections follow the rainn.works/tilecam feature list: grid, zoom, motion view, Picture in
Picture, audio, Watch, any camera, privacy, long watching, setup, pricing, requirements.

**Zoom is the second thing we say, everywhere.** Tiles play the whole picture (aspect fit),
so a pinch is how you fill a tile or look closer, and TileCam keeps that framing per camera,
including in Picture in Picture and when you send a camera to the Watch. The copy, the
second screenshot and the second preview beat all sell that; every screenshot shows tiles
zoomed to fill, as a user gets by pinching.

## Promotional text (170 max), 165 chars

> Every camera you own, live in one calm grid. Pinch any tile to zoom in and TileCam keeps
> your framing, even in Picture in Picture. Runs on your own go2rtc. No cloud.

Promotional text can change any time without a new build, so it is the place for news later.

## Keywords (100 max), 96 chars

```
rtsp,onvif,webrtc,cctv,nvr,ipcam,security,baby,monitor,nanny,pet,homelab,selfhosted,privacy,wall
```

- No words already in the name or subtitle (TileCam, camera, grid, live, go2rtc): Apple
  indexes those anyway.
- Single words, so Apple combines them: "baby monitor", "pet camera", "security camera",
  "camera wall", "ip camera".
- No camera brands, Frigate or Home Assistant: other companies' names in keywords are a
  common rejection reason. They are in the description, which is allowed.

## What's New

> First release. Every camera you own in one live grid, with zoom, motion view, Picture in
> Picture and an Apple Watch app.

App Store Connect hides What's New on an app's first version, so this field may stay empty
for 1.0. Keep this text for the store page "version history" or for 1.0.1.

## Watch Unlock in-app purchase

| Field | Text | Chars |
|---|---|---|
| Display name (30 max) | `Watch Unlock` | 12 |
| Description (55 max) | `See your cameras live on Apple Watch. Pay once.` | 47 |

The current description, "Watch your cameras on Apple Watch. One-time unlock.", is fine;
the new one says the benefit first and the deal second.

## Notes for the team

- **The rainn.works/tilecam page says "Two-way audio".** The app is listen only. The store
  copy says listen only; the website line should change.
- **The website also says "in sync" across devices.** There is no sync between devices.
  The store copy leaves it out.
- **The current listing names the Mac.** Mac is not in v1.0, so the new copy leaves it out
  until it ships.
