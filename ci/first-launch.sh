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
STREAMS="${TILECAM_FIRST_LAUNCH_STREAMS:-garden,porch,driveway,barn}"
mkdir -p "$OUT"
cd "$ROOT"
log() { echo "[$(date +%H:%M:%S)] $*"; }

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

TEST_RUNNER_TILECAM_TEST_SERVER="$SERVER" \
TEST_RUNNER_TILECAM_FIRST_LAUNCH_STREAMS="$STREAMS" \
xcodebuild test-without-building -project TileCam.xcodeproj -scheme TileCam \
  -destination "id=$DEV" -derivedDataPath "$DD" \
  -only-testing:TileCamUITests/FirstLaunchTests \
  -resultBundlePath "$OUT/first-launch.xcresult" "${SIGN[@]}" > "$OUT/test.log" 2>&1
STATUS=$?
kill "$LOGPID" 2>/dev/null || true
grep -E "Test Case|error:|never reached|TEST (SUCCEEDED|FAILED)" "$OUT/test.log" | tail -30
mkdir -p "$OUT/attachments"
xcrun xcresulttool export attachments --path "$OUT/first-launch.xcresult" \
  --output-path "$OUT/attachments" >/dev/null 2>&1 || log "attachment export failed"
log "app log: $(wc -l < "$OUT/app.log") lines"
exit $STATUS
