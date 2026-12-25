#!/bin/bash
# Builds and renders the App Store screenshots.
#   render.sh <raw dir> <out dir>
# Needs python3, docker (ghcr.io/browserless/chromium) and ImageMagick.
set -euo pipefail
# Docker may run on a host that sees this machine's files under another path
# (Tower: the agent container's /home/orca is the host's /mnt/user/Config/orca).
# Paths are rewritten through HOST_PATH_MAP="<here>=<host>" so both sides agree.
HOST_PATH_MAP="${HOST_PATH_MAP:-/home/orca=/mnt/user/Config/orca}"
hostpath() { local p="$1" from="${HOST_PATH_MAP%%=*}" to="${HOST_PATH_MAP#*=}"
  if [ -d "$to" ] && [[ "$p" == "$from"* ]]; then echo "$to${p#$from}"; else echo "$p"; fi; }
HERE="$(hostpath "$(cd "$(dirname "$0")" && pwd)")"
RAW="$(hostpath "$(cd "$1" && pwd)")"; mkdir -p "$2"; OUT="$(hostpath "$(cd "$2" && pwd)")"
python3 "$HERE/build.py" "$RAW" "$OUT/pages"
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$HERE:$HERE:ro" -v "$RAW:$RAW:ro" -v "$OUT:$OUT" \
  --entrypoint node ghcr.io/browserless/chromium:latest "$HERE/render.mjs" "$OUT/pages"
# App Store rejects alpha channels: flatten to opaque sRGB PNGs.
for f in "$OUT"/pages/*.png; do
  convert "$f" -background '#07090d' -alpha remove -alpha off -strip "$OUT/$(basename "$f")"
done
rm -f "$OUT"/pages/*.png
identify "$OUT"/*.png
