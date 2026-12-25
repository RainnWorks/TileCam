#!/bin/bash
# Cold-launch check on a GitHub macOS runner: builds TileCam for the simulator,
# launches it with cameras already saved and checks that every tile, the first
# one included, reaches playing (TileCamUITests/FirstLaunchTests). The app's own
# log is recorded next to the test result, so a stuck tile can be read back.
#
# Runs only against the public demo server, never a home go2rtc server.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$ROOT/build/first-launch}"
DD="$ROOT/build/dd"
SERVER="${TILECAM_TEST_SERVER:-https://tilecam-demo.thenairn.com}"
STREAMS="${TILECAM_FIRST_LAUNCH_STREAMS:-garden,porch,driveway,barn,rabbits,night_street}"
mkdir -p "$OUT"
cd "$ROOT"
log() { echo "[$(date +%H:%M:%S)] $*"; }
# Runs a command with a time limit (macOS has no timeout(1)).
tl() { local secs=$1; shift; "$@" & local pid=$!; ( sleep "$secs"; kill -9 "$pid" 2>/dev/null && echo "[timeout] $*" ) & local w=$!; wait "$pid"; local rc=$?; kill "$w" 2>/dev/null; wait "$w" 2>/dev/null; return $rc; }
# simctl terminate can hang on this app, so stop it by killing its process.
stop_app() { pkill -9 -f "/TileCam.app/TileCam" 2>/dev/null; sleep 2; }

RT=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
rs=[r for r in json.load(sys.stdin)['runtimes'] if r['isAvailable'] and r['platform']=='iOS']
rs.sort(key=lambda r:[int(x) for x in r['version'].split('.')])
print(rs[-1]['identifier'] if rs else '')")
TYPE=$(xcrun simctl list devicetypes -j | python3 -c "
import json,sys,re
names=[d for d in json.load(sys.stdin)['devicetypes']]
for pat in [r'^iPhone 17 Pro Max$', r'^iPhone 16 Pro Max$', r'^iPhone 1\d Pro$', r'^iPhone']:
    m=[d['identifier'] for d in names if re.search(pat, d['name'])]
    if m: print(m[0]); break")
DEV=$(xcrun simctl create "First launch iPhone" "$TYPE" "$RT")
log "runtime $RT, device type $TYPE, device $DEV"

SIGN=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=NO)
log "build-for-testing"
xcodebuild build-for-testing -project TileCam.xcodeproj -scheme TileCam \
  -destination "id=$DEV" -derivedDataPath "$DD" "${SIGN[@]}" \
  > "$OUT/build.log" 2>&1 || { tail -80 "$OUT/build.log"; exit 1; }
log "built"

xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null 2>&1 || true
# Show the app's interpolated values (camera names, states) in the log.
xcrun simctl spawn "$DEV" log config --mode "private_data:on" 2>/dev/null || log "private data logging not enabled"
xcrun simctl spawn "$DEV" log stream --level debug --style compact \
  --predicate 'subsystem == "works.rainn.tilecam"' > "$OUT/app.log" 2>&1 &
LOGPID=$!

# ---- 1. Plain cold launches, read from the app's own log --------------------
# No UI test in the loop, so nothing else loads the simulator. Launch 1 saves
# the cameras (debug launch arguments), launch 2 starts from the saved ones,
# launch 3 is a single camera. A tile counts as playing only when its video
# view has drawn a frame (the "rendered (view)" line), not when the stats
# watchdog sees frames decoding behind a stuck view.
APP=$(find "$DD/Build/Products" -maxdepth 2 -name TileCam.app -path '*iphonesimulator*' | head -n 1)
BUNDLE=works.rainn.tilecam
tl 120 xcrun simctl install "$DEV" "$APP"
PLAY_TIMEOUT="${PLAY_TIMEOUT:-120}"
FAILED=0
SINGLE="${STREAMS%%,*}"
for round in 1 2 3; do
  stop_app
  from=$(wc -l < "$OUT/app.log")
  case $round in
    1) grid="$STREAMS"; tl 60 xcrun simctl launch "$DEV" "$BUNDLE" -uiTestServerURL "$SERVER" -uiTestStreams "$grid" >/dev/null ;;
    2) grid="$STREAMS"; tl 60 xcrun simctl launch "$DEV" "$BUNDLE" >/dev/null ;;
    3) grid="$SINGLE";  tl 60 xcrun simctl launch "$DEV" "$BUNDLE" -uiTestStreams "$grid" >/dev/null ;;
  esac
  IFS=',' read -ra NAMES <<< "$grid"
  t0=$(date +%s); missing=("${NAMES[@]}")
  while [ ${#missing[@]} -gt 0 ] && [ $(( $(date +%s) - t0 )) -lt "$PLAY_TIMEOUT" ]; do
    sleep 3
    still=()
    for n in "${missing[@]}"; do
      tail -n +"$((from + 1))" "$OUT/app.log" | grep -qF "[$n] First video frame rendered (view)" || still+=("$n")
    done
    missing=("${still[@]+"${still[@]}"}")
  done
  tl 30 xcrun simctl io "$DEV" screenshot "$OUT/launch-$round.png" >/dev/null 2>&1 || true
  if [ ${#missing[@]} -eq 0 ]; then
    msg="launch $round: all ${#NAMES[@]} tiles playing after $(( $(date +%s) - t0 ))s (grid: $grid)"
  else
    msg="launch $round: ${missing[*]} never reached playing within ${PLAY_TIMEOUT}s (grid: $grid)"
    FAILED=1
  fi
  log "$msg"; echo "- $msg" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
done

# Six cameras again for the PiP check below.
stop_app
from=$(wc -l < "$OUT/app.log")
tl 60 xcrun simctl launch "$DEV" "$BUNDLE" -uiTestStreams "$STREAMS" >/dev/null
sleep 60

# ---- PiP: leave the app with tiles playing and look for a PiP window --------
# Informational only (the simulator may not float PiP); the result is in the log.
tl 30 xcrun simctl launch "$DEV" com.apple.Preferences >/dev/null 2>&1 || true
sleep 8
tl 30 xcrun simctl io "$DEV" screenshot "$OUT/pip-home.png" >/dev/null 2>&1 || true
pip=$(tail -n +"$((from + 1))" "$OUT/app.log" | grep -E "PiP (supported|did start|failed|will start|possible|prepared|controller)" | sed 's/.*\] //' | tr '\n' ';')
log "PiP: ${pip:-no PiP log lines}"; echo "- PiP: ${pip:-no PiP log lines}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
stop_app

# ---- 2. The same through XCUITest (FirstLaunchTests), Apple Silicon only ----
STATUS=0
if [ "$(uname -m)" = arm64 ]; then
  TEST_RUNNER_TILECAM_TEST_SERVER="$SERVER" \
  TEST_RUNNER_TILECAM_FIRST_LAUNCH_STREAMS="$STREAMS" \
  xcodebuild test-without-building -project TileCam.xcodeproj -scheme TileCam \
    -destination "id=$DEV" -derivedDataPath "$DD" \
    -only-testing:TileCamUITests/FirstLaunchTests \
    -resultBundlePath "$OUT/first-launch.xcresult" "${SIGN[@]}" > "$OUT/test.log" 2>&1
  STATUS=$?
  grep -E "Test Case|error:|never reached|TEST (SUCCEEDED|FAILED)" "$OUT/test.log" | tail -30
  mkdir -p "$OUT/attachments"
  xcrun xcresulttool export attachments --path "$OUT/first-launch.xcresult" \
    --output-path "$OUT/attachments" >/dev/null 2>&1 || log "attachment export failed"
else
  log "Intel runner: UI test skipped (screen reads time out with several live tiles)"
fi
kill "$LOGPID" 2>/dev/null || true
log "app log: $(wc -l < "$OUT/app.log") lines"
[ "$FAILED" = 0 ] && [ "$STATUS" = 0 ]; STATUS=$?
exit $STATUS
