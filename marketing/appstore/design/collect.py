#!/usr/bin/env python3
"""Lays out downloaded capture artifacts as raw/<device>/<shot name>.png.

    python3 collect.py <dir with capture-iphone, capture-ipad, capture-watch>

- Screenshot attachments are renamed to the name the UI test gave them.
- Watch screenshots arrive named (one demo feed launch per screen) and are copied.
- Preview recordings and marks are copied as they are.
"""
import json, os, re, shutil, sys

root = os.path.abspath(sys.argv[1])


def attachments(src, dst, dev):
    for sub in os.listdir(src):
        d = os.path.join(src, sub)
        man = os.path.join(d, "manifest.json")
        if not (sub.endswith("-attachments") and os.path.exists(man)):
            continue
        for test in json.load(open(man)):
            for a in test.get("attachments", []):
                if not a["exportedFileName"].lower().endswith(".png"):
                    continue   # debug descriptions, UI snapshots, failure videos
                name = a.get("suggestedHumanReadableName", a["exportedFileName"])
                if name.startswith(("Debug description", "App UI", "UI Snapshot", "Screenshot")):
                    continue
                name = re.sub(r"_\d+_[0-9A-F-]{36}", "", name)   # "01-grid_0_<uuid>.png"
                if not name.endswith(".png"):
                    name = os.path.splitext(name)[0] + ".png"
                target = os.path.join(dst, name)
                shutil.copy(os.path.join(d, a["exportedFileName"]), target)
                if dev == "ipad" and name.endswith(".png"):
                    # Screenshots come in the framebuffer's portrait orientation; the
                    # iPad shots are landscape (status bar on the right edge).
                    import subprocess
                    w, h = map(int, subprocess.run(["identify", "-format", "%w %h", target],
                                                   capture_output=True, text=True).stdout.split())
                    if h > w:
                        subprocess.run(["mogrify", "-rotate", "-90", target], check=True)
                print(" ", sub, "->", name)


for dev in ("iphone", "ipad", "watch"):
    src = os.path.join(root, f"capture-{dev}")
    if not os.path.isdir(src):
        continue
    dst = os.path.join(root, dev)
    os.makedirs(dst, exist_ok=True)
    print(dev)
    attachments(src, dst, dev)
    for f in os.listdir(src):
        if f.startswith(("preview-raw", "marks-")) or f.endswith(".mov"):
            shutil.copy(os.path.join(src, f), os.path.join(dst, f))
    if dev == "watch":
        # The Watch job shoots finished, named screens (demo feed, one launch each).
        sd = os.path.join(src, "watch-shots")
        for f in sorted(os.listdir(sd)) if os.path.isdir(sd) else []:
            if f.endswith(".png") and os.path.getsize(os.path.join(sd, f)) > 0:
                shutil.copy(os.path.join(sd, f), os.path.join(dst, f))
                print("  ", f)
