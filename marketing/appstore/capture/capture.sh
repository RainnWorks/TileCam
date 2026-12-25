#!/bin/bash
# App Store capture on a GitHub macOS runner. Builds TileCam for the simulator,
# runs AppStoreCaptureTests against the public demo server and collects raw
# screenshots, screen recordings and timing marks into $OUT.
#
#   capture.sh iphone   iPhone 6.9" (Pro Max) screenshots + preview recording
#   capture.sh ipad     iPad 13" screenshots + preview recording
#   capture.sh watch    Apple Watch Ultra (49mm) screenshots, from the debug demo feed
#
# Never point this at a home go2rtc server: only the demo clips may appear.
set -uo pipefail
TARGET="${1:?usage: capture.sh iphone|ipad|watch}"
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${OUT:-$ROOT/build/capture/$TARGET}"
DD="$ROOT/build/dd"
SERVER="${TILECAM_TEST_SERVER:-https://tilecam-demo.thenairn.com}"
mkdir -p "$OUT"
cd "$ROOT"

log() { echo "[$(date +%H:%M:%S)] $*"; }

# ---- pick device types -------------------------------------------------------
devtype() {  # first device type whose name matches any of the given patterns
  for pat in "$@"; do
    id=$(xcrun simctl list devicetypes -j | python3 -c "
import json,sys,re
for d in json.load(sys.stdin)['devicetypes']:
    if re.search(r'''$pat''', d['name']): print(d['identifier']); break")
    [ -n "$id" ] && { echo "$id"; return; }
  done
}
runtime() {  # newest available runtime for a platform (iOS / watchOS)
  xcrun simctl list runtimes -j | python3 -c "
import json,sys
rs=[r for r in json.load(sys.stdin)['runtimes'] if r['isAvailable'] and r['platform']=='$1']
rs.sort(key=lambda r:[int(x) for x in r['version'].split('.')])
print(rs[-1]['identifier'] if rs else '')"
}

IOS_RT=$(runtime iOS); WATCH_RT=$(runtime watchOS)
log "iOS runtime: $IOS_RT  watchOS runtime: $WATCH_RT"
PHONE_TYPE=$(devtype '^iPhone 17 Pro Max$' '^iPhone 16 Pro Max$')
PAD_TYPE=$(devtype '^iPad Pro 13-inch \(M5' '^iPad Pro 13-inch \(M4')
WATCH_TYPE=$(devtype '^Apple Watch Ultra 3' '^Apple Watch Ultra 2')
log "types: $PHONE_TYPE | $PAD_TYPE | $WATCH_TYPE"

case "$TARGET" in
  iphone) DEV=$(xcrun simctl create "Capture iPhone" "$PHONE_TYPE" "$IOS_RT") ;;
  ipad)   DEV=$(xcrun simctl create "Capture iPad" "$PAD_TYPE" "$IOS_RT") ;;
  watch)
    DEV=$(xcrun simctl create "Capture iPhone" "$PHONE_TYPE" "$IOS_RT")
    WATCH=$(xcrun simctl create "Capture Watch" "$WATCH_TYPE" "$WATCH_RT")
    ;;
esac
log "device $DEV ${WATCH:-}"

# ---- build ---------------------------------------------------------------------
SIGN=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=NO)
log "build-for-testing"
xcodebuild build-for-testing -project TileCam.xcodeproj -scheme TileCam \
  -destination "id=$DEV" -derivedDataPath "$DD" "${SIGN[@]}" \
  > "$OUT/build.log" 2>&1 || { tail -80 "$OUT/build.log"; exit 1; }
log "built"

boot() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
}
statusbar() {
  xcrun simctl status_bar "$1" override --time "9:41" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100 \
    2>/dev/null || log "status bar override failed on $1"
}

boot "$DEV"; statusbar "$DEV"
# Light appearance off: TileCam is dark only, but the Home Screen for PiP looks
# better dark too.
xcrun simctl ui "$DEV" appearance dark 2>/dev/null || true

runtest() {  # runtest <method> <result name>
  local marks="$OUT/marks-$2.txt"; : > "$marks"
  TEST_RUNNER_TILECAM_APPSTORE_CAPTURE=1 \
  TEST_RUNNER_TILECAM_TEST_SERVER="$SERVER" \
  TEST_RUNNER_TILECAM_CAPTURE_MARKS="$marks" \
  xcodebuild test-without-building -project TileCam.xcodeproj -scheme TileCam \
    -destination "id=$DEV" -derivedDataPath "$DD" \
    -only-testing:"TileCamUITests/AppStoreCaptureTests/$1" \
    -resultBundlePath "$OUT/$2.xcresult" "${SIGN[@]}" > "$OUT/$2.log" 2>&1
  log "$1 exit $? ($(wc -l < "$marks") marks)"
  mkdir -p "$OUT/$2-attachments"
  xcrun xcresulttool export attachments --path "$OUT/$2.xcresult" \
    --output-path "$OUT/$2-attachments" >/dev/null 2>&1 || log "attachment export failed"
}

record_start() {  # record_start <file>
  xcrun simctl io "$DEV" recordVideo --codec=h264 --force "$1" 2> "$1.log" &
  REC=$!
  # Wait until the recorder says it started, then note the time.
  for _ in $(seq 1 50); do grep -q "Recording started" "$1.log" 2>/dev/null && break; sleep 0.2; done
  python3 -c "import time;print('recstart', time.time())" >> "$1.log"
}
record_stop() { kill -INT "$REC" 2>/dev/null; wait "$REC" 2>/dev/null; sleep 1; }

case "$TARGET" in
  iphone|ipad)
    # scenes.txt can limit a run to some tests per device ("ipad testScreenD_Motion").
    TESTS="testScreenA_Grid testScreenB_ZoomGrid testScreenC_SingleZoom testScreenD_Motion testScreenE_Audio testScreenF_Panels testPreview"
    PICK=$(awk -v t="$TARGET" '$1==t {$1=""; print}' "$ROOT/marketing/appstore/capture/scenes.txt" 2>/dev/null)
    [ -n "${PICK// }" ] && TESTS="$PICK"
    log "tests: $TESTS"
    for m in $TESTS; do
      if [ "$m" = testPreview ]; then
        record_start "$OUT/preview-raw.mov"
        runtest testPreview preview
        record_stop
      else
        runtest "$m" "screens-${m#testScreen}"
      fi
    done
    ;;
  watch)
    # The Watch runs on its own with the debug-only demo feed (DemoFeed.swift):
    # it reads the demo server directly instead of the iPhone, because
    # WatchConnectivity between simulators is unreliable. Each scene is a fresh
    # launch with launch arguments, then a screenshot.
    APPDIR=$(find "$DD/Build/Products" -maxdepth 2 -name "TileCamWatch.app" -path "*watchsimulator*" | head -1)
    log "watch app: $APPDIR"
    boot "$WATCH"; statusbar "$WATCH"
    xcrun simctl install "$WATCH" "$APPDIR" || { log "watch install failed"; exit 1; }
    mkdir -p "$OUT/watch-shots"
    BUNDLE=works.rainn.tilecam.watchkitapp
    # scene <name> <seconds> [launch args...]
    scene() {
      local name="$1" wait="$2"; shift 2
      xcrun simctl terminate "$WATCH" "$BUNDLE" 2>/dev/null || true
      xcrun simctl launch "$WATCH" "$BUNDLE" -uiTestDemoFeed YES -watchUnlocked YES "$@" \
        || log "launch failed: $name"
      sleep "$wait"
      xcrun simctl io "$WATCH" screenshot "$OUT/watch-shots/$name.png" >/dev/null 2>&1 \
        && log "shot $name" || log "shot failed: $name"
    }
    # Camera list, two cameras showing on the iPhone.
    scene watch-list 12 -uiTestDemoOnPhone porch,rabbits
    # Single cameras, zoomed onto their subject as if sent from a pinched tile.
    scene watch-rabbits 14 -uiTestDemoCamera rabbits -uiTestDemoZoom 2.0 -uiTestDemoCenterX 0.66 -uiTestDemoCenterY 0.42
    scene watch-garden 14 -uiTestDemoCamera garden -uiTestDemoZoom 1.6 -uiTestDemoCenterX 0.48 -uiTestDemoCenterY 0.5
    scene watch-porch 14 -uiTestDemoCamera porch -uiTestDemoZoom 1.5 -uiTestDemoCenterX 0.45 -uiTestDemoCenterY 0.5
    scene watch-driveway 14 -uiTestDemoCamera driveway -uiTestDemoZoom 1.4 -uiTestDemoCenterX 0.32 -uiTestDemoCenterY 0.55
    scene watch-barn 14 -uiTestDemoCamera barn -uiTestDemoZoom 1.4 -uiTestDemoCenterX 0.52 -uiTestDemoCenterY 0.62
    ;;
esac

# simctl's raw recordings run to gigabytes. Keep a near-lossless copy at native
# size instead, with each frame's original timing (the editor relies on it).
for mov in "$OUT"/*.mov; do
  [ -f "$mov" ] || continue
  if command -v ffmpeg >/dev/null; then
    ffmpeg -v error -y -i "$mov" -c:v libx264 -preset veryfast -crf 16 -fps_mode passthrough -an "${mov%.mov}.small.mov" \
      && mv "${mov%.mov}.small.mov" "$mov"
  fi
done

# Keep the xcresult bundles out of the artifact: attachments are exported.
rm -rf "$OUT"/*.xcresult
ls -la "$OUT"
log "done"
