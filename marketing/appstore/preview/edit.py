#!/usr/bin/env python3
"""Cuts a raw simulator recording into an App Store app preview.

    python3 edit.py <iphone|ipad> <capture dir> <out dir>

<capture dir> is one device's capture artifact: preview-raw.mov, its .log (with the
recorder start time) and marks-preview.txt (beat times written by the UI test).

Output, to Apple's app preview spec:
  iPhone 6.9"  886x1920 portrait     iPad 13"  1600x1200 landscape
  H.264 High, level 4.0, 30 fps, yuv420p, ~10 Mbps, AAC stereo 256 kbps 48 kHz
  (silent track), .mp4, 15-30 s. Plus a poster frame PNG at POSTER_AT seconds.

Captions are PNGs rendered with the screenshot type (captions.html via render.mjs),
faded in and out over each beat. Footage is only ever the real app.
"""
import json, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE = {"iphone": (886, 1920), "ipad": (1600, 1200)}
XF = 0.35          # crossfade between beats, seconds
POSTER_AT = 7.0    # set as the poster time on upload: the full, calm grid

# Beats: (caption, [cuts]). Each cut is (start mark, offset, end mark, offset, max
# length), offsets in seconds. The test marks right after each gesture, because
# finding an element can take seconds while six tiles play. A beat's caption fades
# in on its first cut and out on its last.
BEATS = [
    ("Every camera. One calm grid.", [("grid-start", -0.2, "grid-full", 0.6, 6.5),
                                      ("grid-clean", -0.3, "grid-clean", 2.4, 2.7)]),
    ("Pinch to frame any camera.",   [("pinch1", -2.4, "pinch1", 1.6, 4.0),
                                      ("pinch2", -2.0, "pinch2", 1.8, 3.8)]),
    ("See the smallest movement.",   [("motion1", -0.4, "motion1", 2.2, 2.6),
                                      ("motion2", -0.3, "motion2", 2.2, 2.5),
                                      ("motion3", -0.3, "motion3", 2.4, 2.7)]),
    (None,                           [("end", -2.8, "end", 0.0, 2.8)]),
]

def sh(cmd):
    print("+", " ".join(cmd) if isinstance(cmd, list) else cmd)
    subprocess.run(cmd, check=True)


def probe(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                          "stream=width,height:format=duration", "-of", "json", path],
                         capture_output=True, text=True, check=True).stdout
    d = json.loads(out)
    if not d.get("streams"):
        return 0, 0, 0.0
    return d["streams"][0]["width"], d["streams"][0]["height"], float(d["format"].get("duration", 0))


def main(device, cap, out):
    os.makedirs(out, exist_ok=True)
    raw = os.path.join(cap, "preview-raw.mov")
    rec_start = float(re.search(r"recstart ([\d.]+)", open(raw + ".log").read()).group(1))
    marks = {}
    for line in open(os.path.join(cap, "marks-preview.txt")):
        _, name, t = line.split()
        marks[name] = float(t) - rec_start
    print("marks (s into recording):", {k: round(v, 2) for k, v in marks.items()})
    rw, rh, dur = probe(raw)
    W, H = SIZE[device]

    # simctl records the framebuffer in the device's native orientation. A landscape
    # iPad comes out portrait with the picture turned, so turn it back.
    rotate = ""
    if device == "ipad" and rh > rw:
        rotate = "transpose=2,"   # landscapeLeft: home side on the right
    if device == "iphone" and rw > rh:
        rotate = "transpose=1,"
    fit = f"{rotate}scale={W}:{H}:force_original_aspect_ratio=increase:flags=lanczos,crop={W}:{H},fps=30,format=yuv420p"

    # simctl writes a frame only when the screen changes, so a still moment has no
    # frames at all. Make one constant 30 fps, final-size copy first (each gap holds
    # the previous frame), then cut beats from that.
    cfr = os.path.join(out, f"{device}-cfr.mp4")
    sh(["ffmpeg", "-y", "-v", "error", "-i", raw, "-vf", fit, "-fps_mode", "cfr", "-an",
        "-c:v", "libx264", "-preset", "fast", "-crf", "12", cfr])
    raw = cfr
    fit = "null"

    caps_dir = os.path.join(out, "captions")
    segs = []
    for bi, (caption, cuts) in enumerate(BEATS):
        for ci, (a, ao, b, bo, maxlen) in enumerate(cuts):
            if a not in marks or b not in marks:
                print("skip cut", bi, ci, "missing marks"); continue
            start = max(0, marks[a] + ao)
            end = min(dur, marks[b] + bo, start + maxlen)
            if end - start < 1.0:
                continue
            seg = os.path.join(out, f"seg{bi}-{ci}.mp4")
            length = end - start
            cmd = ["ffmpeg", "-y", "-v", "error", "-ss", f"{start:.3f}", "-t", f"{length:.3f}", "-i", raw]
            png = os.path.join(caps_dir, f"{device}-cap{bi}.png")
            if caption and os.path.exists(png):
                fades = ["format=rgba"]
                if ci == 0:
                    fades.append("fade=in:st=0.25:d=0.35:alpha=1")
                if ci == len(cuts) - 1:
                    fades.append(f"fade=out:st={max(0.5, length - 0.6):.2f}:d=0.35:alpha=1")
                cmd += ["-loop", "1", "-t", f"{length:.3f}", "-i", png, "-filter_complex",
                        f"[0:v]{fit}[v];[1:v]{','.join(fades)}[c];[v][c]overlay=0:0:format=auto,format=yuv420p[o]",
                        "-map", "[o]"]
            else:
                cmd += ["-vf", fit]
            cmd += ["-an", "-c:v", "libx264", "-preset", "slow", "-crf", "14", seg]
            sh(cmd)
            real = probe(seg)[2]
            if real < 1.0:
                print("skip cut", bi, ci, "too short"); os.remove(seg); continue
            segs.append((seg, real))

    # Join the beats with short crossfades.
    inputs, filt, last, offset = [], [], "0:v", 0.0
    for k, (seg, length) in enumerate(segs):
        inputs += ["-i", seg]
    for k in range(1, len(segs)):
        offset += segs[k - 1][1] - XF
        lbl = f"x{k}"
        filt.append(f"[{last}][{k}:v]xfade=transition=fade:duration={XF}:offset={offset:.3f}[{lbl}]")
        last = lbl
    total = sum(l for _, l in segs) - XF * (len(segs) - 1)
    print(f"total {total:.2f}s")
    if not 15 <= total <= 30:
        print("WARNING: preview must be 15-30 s")
    name = {"iphone": "iphone-6.9-preview.mp4", "ipad": "ipad-13-preview.mp4"}[device]
    final = os.path.join(out, name)
    fc = ";".join(filt) + (";" if filt else "") + f"[{last}]fps=30,format=yuv420p[v]"
    sh(["ffmpeg", "-y", "-v", "error", *inputs,
        "-f", "lavfi", "-t", f"{total:.3f}", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
        "-filter_complex", fc, "-map", "[v]", "-map", f"{len(segs)}:a",
        "-c:v", "libx264", "-profile:v", "high", "-level:v", "4.0", "-pix_fmt", "yuv420p",
        "-b:v", "10M", "-maxrate", "12M", "-bufsize", "20M", "-r", "30", "-g", "30",
        "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
        "-movflags", "+faststart", "-shortest", final])
    sh(["ffmpeg", "-y", "-v", "error", "-ss", f"{POSTER_AT}", "-i", final, "-frames:v", "1",
        os.path.join(out, name.replace(".mp4", "-poster.png"))])
    for seg, _ in segs:
        os.remove(seg)
    os.remove(cfr)
    print("wrote", final)


if __name__ == "__main__":
    main(*sys.argv[1:4])
