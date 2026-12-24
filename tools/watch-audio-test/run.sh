#!/usr/bin/env bash
#
# Tests the Watch audio path on a Mac, no Watch needed: go2rtc's audio-only MP4
# -> FMP4AudioDemuxer (iPhone) -> ADTS chunks -> AACStreamDecoder (Watch).
# The fixture is a 440 Hz tone in the same box layout go2rtc 1.11 sends for
# /api/stream.mp4?src=<camera>&audio=aac.
#
# Usage: tools/watch-audio-test/run.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun swiftc -O \
  Shared/ADTS.swift \
  GlassView/Services/FMP4AudioDemuxer.swift \
  TileCamWatch/Services/AACStreamDecoder.swift \
  tools/watch-audio-test/main.swift \
  -o "$out/watch-audio-test"
"$out/watch-audio-test" tools/watch-audio-test/tone-go2rtc.mp4
