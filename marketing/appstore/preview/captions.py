#!/usr/bin/env python3
"""Writes the caption overlay pages for the app previews (transparent, full frame).

    python3 captions.py <out dir>     then: node ../design/render.mjs <out dir>
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from edit import BEATS, SIZE

HERE = os.path.dirname(os.path.abspath(__file__))
FONTS = os.path.join(HERE, "..", "design", "fonts")

PAGE = """<!doctype html><html><head><meta charset="utf-8"><style>
@font-face {{ font-family: InterDisplay; font-weight: 600; src: url('fonts/InterDisplay-SemiBold.woff2'); }}
* {{ margin: 0; padding: 0; }}
html, body {{ width: {W}px; height: {H}px; background: transparent; overflow: hidden; }}
.cap {{ position: absolute; left: 50%; top: {top}px; transform: translateX(-50%); white-space: nowrap;
  display: inline-flex; align-items: center; gap: {gap}px;
  font: 600 {fs}px/1 InterDisplay; letter-spacing: -0.01em; color: #fff;
  padding: {py}px {px}px; border-radius: 999px;
  background: rgba(12,14,18,.72); border: 1.5px solid rgba(255,255,255,.16);
  box-shadow: 0 10px 40px rgba(0,0,0,.45); }}
.cap i {{ width: {dot}px; height: {dot}px; border-radius: 50%; background: #34c759; box-shadow: 0 0 {dot}px #34c759; }}
</style></head><body><div class="cap"><i></i>{text}</div></body></html>"""

if __name__ == "__main__":
    out = os.path.abspath(sys.argv[1])
    os.makedirs(out, exist_ok=True)
    if not os.path.exists(os.path.join(out, "fonts")):
        os.symlink(os.path.abspath(FONTS), os.path.join(out, "fonts"))
    jobs = []
    for device, (W, H) in SIZE.items():
        m = dict(W=W, H=H, top=150, fs=40, py=22, px=34, gap=16, dot=12) if device == "iphone" else \
            dict(W=W, H=H, top=64, fs=40, py=22, px=36, gap=16, dot=12)
        for i, beat in enumerate(BEATS):
            if not beat[0]:
                continue
            name = f"{device}-cap{i}"
            open(os.path.join(out, name + ".html"), "w").write(PAGE.format(text=beat[0], **m))
            jobs.append({"html": name + ".html", "png": name + ".png", "w": W, "h": H, "transparent": True})
    json.dump(jobs, open(os.path.join(out, "jobs.json"), "w"), indent=1)
    print(len(jobs), "caption pages")
