# TileCam for Android

The Android app: Kotlin and Jetpack Compose, Material 3 Expressive, with frosted glass for
the controls that sit over the video. Same features as the Apple app, talking to the same
go2rtc server the same way: `GET /api/streams` for the camera list, and one
`POST /api/webrtc?src=NAME` per tile for live video and audio over WebRTC (Google's
WebRTC, `io.github.webrtc-sdk:android`).

Not on Android (Apple only for now): the Apple Watch app and its unlock purchase, and the
motion views (Breathing, Motion Flow, Heat Map).

## Build

On Tower, in a JDK container (nothing to install):

```sh
./build.sh          # unit tests, then dist/tilecam.apk (release, signed)
./build.sh test     # unit tests only
```

Anywhere else, with JDK 21 and the Android SDK (compileSdk 37): `gradle assembleRelease`.
Without the signing key, release builds are signed with the debug key.

**Signing key:** `/mnt/user/Internal/phone-copy/tilecam.keystore` and
`tilecam-signing.properties` on Tower, backed up in 1Password (vault claw, "TileCam APK
signing keystore" and "TileCam APK signing properties"). Android only installs an update
signed with the same key, so the key and the app id `works.rainn.tilecam` never change.

## Install on the Pixel

Through Tower Tools, which downloads it from Tower and installs it (the first install asks
for one confirmation on the phone, later ones are silent):

```sh
/mnt/user/HQ/thenairn.com/src/hardware/udm/wifi/pixel/build.sh push-install dist/tilecam.apk
```
