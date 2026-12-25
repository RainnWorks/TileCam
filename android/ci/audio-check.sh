#!/bin/bash
# Android tile audio check, run inside the emulator job (.github/workflows/android-audio.yml).
# A go2rtc on the runner serves two synthetic cameras: a 440 Hz tone as PCMA 8 kHz (what
# Tapo-style RTSP cameras send) and an 880 Hz tone as Opus. TileCam opens both tiles and
# its log must show each tile's audio decoded and played: samples growing, level above 0.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="${OUT:-$HERE/../build/audio-check}"
mkdir -p "$OUT"
APK="$HERE/../app/build/outputs/apk/debug/app-debug.apk"
PKG=works.rainn.tilecam
log() { echo "[$(date +%H:%M:%S)] $*"; }
summary() { log "$*"; echo "- $*" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

adb install -r "$APK" >/dev/null
# Preset the server (the host, as the emulator sees it) and the two cameras.
adb shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/tilecam.xml'" <<'XML'
<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<map>
    <string name="serverURL">http://10.0.2.2:1984</string>
    <string name="selectedStreamNames">[&quot;tone_pcma&quot;,&quot;tone_opus&quot;]</string>
</map>
XML
adb logcat -c
adb shell am start -n "$PKG/.MainActivity" >/dev/null
sleep "${AUDIO_WAIT:-60}"
adb logcat -d > "$OUT/logcat.txt"
adb exec-out screencap -p > "$OUT/screen.png" || true

FAILED=0
for n in tone_pcma tone_opus; do
  last=$(grep -F "[$n] Audio stats:" "$OUT/logcat.txt" | tail -n 1 | sed 's/.*Audio stats: //')
  if echo "$last" | python3 -c "
import sys,re
kv=dict(re.findall(r'(\w+)=(\S+)', sys.stdin.read()))
num=lambda k: float(kv.get(k,'0') if kv.get(k,'null')!='null' else 0)
sys.exit(0 if num('samples')>0 and num('level')>0 and kv.get('enabled')=='true' else 1)"; then
    summary "$n plays sound ($last)"
  else
    summary "$n has NO sound (${last:-no audio stats line})"
    FAILED=1
  fi
done
grep -E "WebRTC|AudioTrack|WebRtcAudio" "$OUT/logcat.txt" | grep -v "ICE candidate" | tail -60
exit $FAILED
