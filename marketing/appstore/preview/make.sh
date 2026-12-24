#!/bin/bash
# Renders caption overlays, then edits each device's preview.
#   make.sh <capture root with iphone/ and ipad/> <out dir>
set -euo pipefail
HOST_PATH_MAP="${HOST_PATH_MAP:-/home/orca=/mnt/user/Config/orca}"
hostpath() { local p="$1" from="${HOST_PATH_MAP%%=*}" to="${HOST_PATH_MAP#*=}"
  if [ -d "$to" ] && [[ "$p" == "$from"* ]]; then echo "$to${p#$from}"; else echo "$p"; fi; }
HERE="$(hostpath "$(cd "$(dirname "$0")" && pwd)")"
CAP="$(hostpath "$(cd "$1" && pwd)")"; mkdir -p "$2"; OUT="$(hostpath "$(cd "$2" && pwd)")"
python3 "$HERE/captions.py" "$OUT/captions"
docker run --rm --user "$(id -u):$(id -g)" -v "$HERE/..:$HERE/..:ro" -v "$OUT:$OUT" \
  --entrypoint node ghcr.io/browserless/chromium:latest "$HERE/../design/render.mjs" "$OUT/captions"
for d in iphone ipad; do
  if [ -f "$CAP/$d/preview-raw.mov" ]; then python3 "$HERE/edit.py" "$d" "$CAP/$d" "$OUT"; fi
done
ls -la "$OUT"
