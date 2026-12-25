#!/bin/sh
# TileCam for Android: test and build on Tower, in a JDK container (nothing is installed
# on Tower or in a home folder). Same toolchain as Tower Tools.
#
#   ./build.sh          unit tests, then the signed release APK in dist/tilecam.apk
#   ./build.sh test     unit tests only
#   ./build.sh debug    debug APK in dist/tilecam-debug.apk (for the emulator)
#
# SDK /mnt/user/HQ/tools/android-sdk, Gradle /mnt/user/HQ/tools/gradle-9.9.1, caches in
# /mnt/user/HQ/tools/gradle-home. Signing key /mnt/user/Internal/phone-copy/tilecam.keystore
# with its passwords in tilecam-signing.properties beside it, never in git. Android only
# installs updates signed with the same key, so the key and works.rainn.tilecam stay fixed.
#
# Installing on Tom's Pixel goes through Tower Tools:
#   /mnt/user/HQ/thenairn.com/src/hardware/udm/wifi/pixel/build.sh push-install dist/tilecam.apk
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
T=/mnt/user/HQ/tools
# Docker runs on the host: give it the host's path to this folder (agents see /home/orca,
# which is /mnt/user/Config/orca on Tower).
SRC=${HOST_DIR:-$(echo "$HERE" | sed 's#^/home/orca/#/mnt/user/Config/orca/#')}
VERSION_CODE=$(git -C "$HERE" rev-list --count HEAD 2>/dev/null || echo 1)

gradle() {
  mkdir -p "$T/gradle-home"
  docker run --rm \
    -v "$SRC":/src -v "$T/android-sdk":/sdk -v "$T/gradle-9.9.1":/gradle:ro \
    -v "$T/gradle-home":/gradle-home -v /mnt/user/Internal/phone-copy:/key:ro \
    -e ANDROID_HOME=/sdk -e GRADLE_USER_HOME=/gradle-home -e VERSION_CODE="$VERSION_CODE" \
    -e SIGNING_PROPS="${SIGNING_PROPS:-/key/tilecam-signing.properties}" \
    -w /src eclipse-temurin:21-jdk \
    /gradle/bin/gradle --no-daemon -q --console=plain "$@"
}

case "${1:-build}" in
build)
  gradle testDebugUnitTest assembleRelease
  mkdir -p "$HERE/dist"
  cp "$HERE/app/build/outputs/apk/release/app-release.apk" "$HERE/dist/tilecam.apk"
  "$T/android-sdk/build-tools/36.0.0/aapt" dump badging "$HERE/dist/tilecam.apk" | head -1
  echo "built: $HERE/dist/tilecam.apk"
  ;;
test)
  gradle testDebugUnitTest
  echo "unit tests passed"
  ;;
debug)
  gradle assembleDebug
  mkdir -p "$HERE/dist"
  cp "$HERE/app/build/outputs/apk/debug/app-debug.apk" "$HERE/dist/tilecam-debug.apk"
  echo "built: $HERE/dist/tilecam-debug.apk"
  ;;
*) echo "usage: $0 [build|test|debug]" >&2; exit 2 ;;
esac
