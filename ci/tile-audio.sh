#!/bin/bash
# Tile audio check on a GitHub macOS runner: does a tile with an audio track
# actually play sound, and do several tiles mix together?
#
# Two sources, both public or synthetic, never a home camera:
#   1. A go2rtc started here, serving two test cameras made by ffmpeg: a 440 Hz
#      tone as PCMA 8 kHz in 100 ms packets (what Tapo-style RTSP cameras send,
#      800 bytes a packet) and an 880 Hz tone
#      as Opus 48 kHz.
#   2. The public demo server (garden and porch have sound, Opus).
#
# Launches TileCam on an iPad simulator with each grid and reads the app log:
#   "[name] Audio stats: ... samples=N ... level=L"  per tile, from WebRTC stats
#   "Playout meter: callbacks=N peak=P ..."          what reached the speaker
# A tile passes when its samples keep growing and its level is above zero; the
# grid passes when the playout meter shows sound (peak above zero).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$ROOT/build/tile-audio}"
DD="$ROOT/build/dd"
DEMO="${TILECAM_TEST_SERVER:-https://tilecam-demo.thenairn.com}"
mkdir -p "$OUT"
cd "$ROOT"
log() { echo "[$(date +%H:%M:%S)] $*"; }
summary() { [ -n "${QUIET:-}" ] && return 0; log "$*"; echo "- $*" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; }
tl() { local secs=$1; shift; "$@" & local pid=$!; ( sleep "$secs"; kill -9 "$pid" 2>/dev/null && echo "[timeout] $*" ) & local w=$!; wait "$pid"; local rc=$?; kill "$w" 2>/dev/null; wait "$w" 2>/dev/null; return $rc; }
stop_app() { pkill -9 -f "/TileCam.app/TileCam" 2>/dev/null; sleep 2; }

# ---- Local go2rtc with two tone cameras ------------------------------------
TOOLS="$ROOT/build/audio-tools"
mkdir -p "$TOOLS"
ARCH=$([ "$(uname -m)" = arm64 ] && echo arm64 || echo amd64)
# A prebuilt static ffmpeg (with x264 and Opus): Homebrew builds it from source
# on Intel runners, which takes longer than the whole job may.
FFARCH=$([ "$ARCH" = arm64 ] && echo arm64 || echo x64)
curl -sSL "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffmpeg-darwin-${FFARCH}.gz" | gunzip > "$TOOLS/ffmpeg"
chmod +x "$TOOLS/ffmpeg"
export PATH="$TOOLS:$PATH"
ffmpeg -hide_banner -version | head -n 1
curl -sSL "https://github.com/AlexxIT/go2rtc/releases/download/v1.11.0/go2rtc_darwin_${ARCH}.tar.gz" | tar -xz -C "$TOOLS"
G2=$(find "$TOOLS" -type f -name 'go2rtc*' ! -name '*.yaml' ! -name '*.log' | head -n 1)
[ "$G2" = "$TOOLS/go2rtc" ] || mv "$G2" "$TOOLS/go2rtc"
chmod +x "$TOOLS/go2rtc"
"$TOOLS/go2rtc" -version || { log "go2rtc did not install"; exit 1; }

# 20 s loops, made once: H.264 test pattern plus a tone.
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i testsrc2=size=640x360:rate=15 -f lavfi -i sine=frequency=440:sample_rate=8000 -t 20 \
  -c:v libx264 -preset ultrafast -profile:v baseline -pix_fmt yuv420p -g 15 \
  -af asetnsamples=n=800:p=0 -c:a pcm_alaw -ar 8000 -ac 1 "$TOOLS/tone_pcma.mkv"
ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i testsrc2=size=640x360:rate=15 -f lavfi -i sine=frequency=880:sample_rate=48000 -t 20 \
  -c:v libx264 -preset ultrafast -profile:v baseline -pix_fmt yuv420p -g 15 \
  -c:a libopus -ar 48000 -ac 2 "$TOOLS/tone_opus.mkv"

cat > "$TOOLS/go2rtc.yaml" <<EOF
api: { listen: "127.0.0.1:1984" }
rtsp: { listen: "127.0.0.1:8554" }
webrtc: { listen: ":8555" }
ffmpeg: { bin: "$TOOLS/ffmpeg", file: "-re -stream_loop -1 -i {input}" }
streams:
  tone_pcma: "exec:$TOOLS/ffmpeg -hide_banner -re -stream_loop -1 -i $TOOLS/tone_pcma.mkv -c copy -rtsp_transport tcp -f rtsp {output}"
  tone_opus: "ffmpeg:$TOOLS/tone_opus.mkv#video=copy#audio=copy"
EOF
"$TOOLS/go2rtc" -config "$TOOLS/go2rtc.yaml" > "$OUT/go2rtc.log" 2>&1 &
G2PID=$!
sleep 3
LOCAL=http://127.0.0.1:1984
for s in tone_pcma tone_opus; do
  bash tools/check-stream-audio.sh "$s" "$LOCAL" | tail -2
done

# ---- Build and boot an iPad simulator ---------------------------------------
RT=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
rs=[r for r in json.load(sys.stdin)['runtimes'] if r['isAvailable'] and r['platform']=='iOS']
rs.sort(key=lambda r:[int(x) for x in r['version'].split('.')])
print(rs[-1]['identifier'] if rs else '')")
TYPE=$(xcrun simctl list devicetypes -j | python3 -c "
import json,sys,re
names=[d for d in json.load(sys.stdin)['devicetypes']]
for pat in [r'^iPad Pro 13-inch', r'^iPad Pro', r'^iPad Air', r'^iPad']:
    m=[d['identifier'] for d in names if re.search(pat, d['name'])]
    if m: print(m[-1]); break")
DEV=$(xcrun simctl create "Tile audio iPad" "$TYPE" "$RT")
log "runtime $RT, device type $TYPE, device $DEV"

SIGN=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGNING_REQUIRED=NO)
log "build"
xcodebuild build -project TileCam.xcodeproj -scheme TileCam \
  -destination "id=$DEV" -derivedDataPath "$DD" "${SIGN[@]}" \
  > "$OUT/build.log" 2>&1 || { tail -80 "$OUT/build.log"; exit 1; }
log "built"

xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null 2>&1 || true
xcrun simctl spawn "$DEV" log stream --level debug --style compact \
  --predicate 'subsystem == "works.rainn.tilecam"' > "$OUT/app.log" 2>&1 &
LOGPID=$!
APP=$(find "$DD/Build/Products" -maxdepth 2 -name TileCam.app -path '*iphonesimulator*' | head -n 1)
BUNDLE=works.rainn.tilecam
tl 120 xcrun simctl install "$DEV" "$APP"

# Launches TileCam (args passed through) and confirms its process is up. A cold
# Intel simulator can let `simctl launch` time out without starting the app.
launch_app() {
  local i
  for i in 1 2 3; do
    tl 120 xcrun simctl launch "$DEV" "$BUNDLE" "$@" >/dev/null 2>&1
    sleep 3
    pgrep -f "/TileCam.app/TileCam" >/dev/null && return 0
    log "launch attempt $i did not start TileCam, retrying"
  done
  return 1
}

# Reads the app log from line $1 on and checks each named tile and the meter.
check_round() {
  local from=$1 label=$2; shift 2
  local ok=0 lines
  lines=$(tail -n +"$((from + 1))" "$OUT/app.log")
  for n in "$@"; do
    local last
    last=$(echo "$lines" | grep -F "[$n] Audio stats:" | tail -n 1 | sed 's/.*Audio stats: //')
    if echo "$last" | python3 -c "
import sys,re
s=sys.stdin.read()
kv=dict(re.findall(r'(\w+)=(\S+)', s))
ok = int(kv.get('samples','0'))>0 and float(kv.get('level','0'))>0 and kv.get('enabled')=='true'
sys.exit(0 if ok else 1)"; then
      summary "$label: $n plays sound ($last)"
    else
      summary "$label: $n has NO sound (${last:-no audio stats line})"
      ok=1
    fi
  done
  local meter peak
  meter=$(echo "$lines" | grep -F "Playout meter:" | tail -n 3 | sed 's/.*Playout meter: //')
  peak=$(echo "$meter" | sed -n 's/.*peak=\([0-9]*\).*/\1/p' | sort -n | tail -n 1)
  if [ "${peak:-0}" -gt 0 ]; then
    summary "$label: speaker gets sound (meter: $(echo "$meter" | tail -n 1))"
  else
    summary "$label: speaker gets SILENCE (meter: ${meter:-no meter line})"
    ok=1
  fi
  return $ok
}

# Waits (up to AUDIO_TIMEOUT s) until, since line $1, each named tile has
# logged audio stats twice, the speaker meter twice, and the round's check
# passes. A slow simulator start, or the local test server's feed stalling on
# a busy runner (the tile then reconnects), isn't read as silence; a tile that
# never plays still fails when the time runs out.
wait_for_audio() {
  local from=$1; shift
  local t0 ok n
  t0=$(date +%s)
  while [ $(( $(date +%s) - t0 )) -lt "${AUDIO_TIMEOUT:-150}" ]; do
    ok=1
    for n in "$@"; do
      [ "$(tail -n +"$((from + 1))" "$OUT/app.log" | grep -cF "[$n] Audio stats:")" -ge 2 ] || ok=0
    done
    [ "$(tail -n +"$((from + 1))" "$OUT/app.log" | grep -cF "Playout meter:")" -ge 2 ] || ok=0
    [ $ok = 1 ] && QUIET=1 check_round "$from" wait "$@" && return 0
    sleep 5
  done
  return 1
}

FAILED=0
run_round() {
  local label=$1 server=$2 grid=$3
  stop_app
  local from
  from=$(wc -l < "$OUT/app.log")
  launch_app -uiTestServerURL "$server" -uiTestStreams "$grid" || log "$label: TileCam did not start"
  IFS=',' read -ra NAMES <<< "$grid"
  wait_for_audio "$from" "${NAMES[@]}" || log "$label: tiles slow to report audio"
  tl 30 xcrun simctl io "$DEV" screenshot "$OUT/$label.png" >/dev/null 2>&1 || true
  check_round "$from" "$label" "${NAMES[@]}" || FAILED=1
}

# The speaker meter from line $1 on: the last two lines must show sound.
check_speaker() {
  local from=$1 label=$2 meter
  meter=$(tail -n +"$((from + 1))" "$OUT/app.log" | grep -F "Playout meter:" | tail -n 2 | sed 's/.*Playout meter: //')
  if [ "$(echo "$meter" | grep -c 'peak=[1-9]')" -ge 2 ]; then
    summary "$label: speaker gets sound (meter: $(echo "$meter" | tail -n 1))"
  else
    summary "$label: speaker gets SILENCE (meter: $(echo "${meter:-no meter line}" | tr '\n' ' '))"
    return 1
  fi
}

run_round local "$LOCAL" "tone_pcma,tone_opus"

# Same launch, still playing: an audio interruption that begins and never ends
# (iOS does this after Siri, an alarm, a call or another app's sound). The
# sound must come back on its own while the app stays open.
from=$(wc -l < "$OUT/app.log")
xcrun simctl spawn "$DEV" notifyutil -p works.rainn.tilecam.debug.interrupt
sleep 4
if tail -n +"$((from + 1))" "$OUT/app.log" | grep -qF "interruption began"; then
  log "interruption posted"
  sleep 25
  from=$(wc -l < "$OUT/app.log")
  sleep 12
  check_speaker "$from" "interruption with no end" || FAILED=1
else
  summary "interruption with no end: the test hook did not fire"
  FAILED=1
fi

# Leave the app (the simulator has no PiP, so live media is suspended) and
# come back: the tiles reconnect and the sound must play again.
tl 30 xcrun simctl launch "$DEV" com.apple.Preferences >/dev/null 2>&1 || true
sleep 8
from=$(wc -l < "$OUT/app.log")
launch_app || log "back from the Home Screen: TileCam did not start"
wait_for_audio "$from" tone_pcma tone_opus || log "back from the Home Screen: tiles slow to report audio"
check_round "$from" "back from the Home Screen" tone_pcma tone_opus || FAILED=1

run_round demo "$DEMO" "garden,porch"
stop_app

kill "$LOGPID" "$G2PID" 2>/dev/null || true
grep -E "AudioDevice|AudioSession|Audio stats|Audio track|audio unavailable|interruption|stalled" "$OUT/app.log" | grep -v "Audio stats" | head -80
log "app log: $(wc -l < "$OUT/app.log") lines"
exit $FAILED
