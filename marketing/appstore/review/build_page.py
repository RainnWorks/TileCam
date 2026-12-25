#!/usr/bin/env python3
"""Builds one self-contained HTML page (images and videos inline) to review the
App Store copy, screenshots and previews on a phone.

    python3 build_page.py <marketing/appstore dir> <out.html>
"""
import base64, html, os, subprocess, sys, tempfile, json

A = os.path.abspath(sys.argv[1])
OUT = sys.argv[2]
TMP = tempfile.mkdtemp()


def read(name):
    return open(os.path.join(A, "copy", name)).read().strip()


def jpeg(path, width, q=82):
    out = os.path.join(TMP, os.path.basename(path) + f".{width}.jpg")
    subprocess.run(["convert", path, "-resize", f"{width}x", "-quality", str(q), "-strip", out], check=True)
    return "data:image/jpeg;base64," + base64.b64encode(open(out, "rb").read()).decode()


def small_video(path, width):
    out = os.path.join(TMP, os.path.basename(path) + ".small.mp4")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", path, "-vf", f"scale={width}:-2",
                    "-c:v", "libx264", "-preset", "slow", "-b:v", "1100k", "-maxrate", "1500k",
                    "-bufsize", "3000k", "-an", "-movflags", "+faststart", out], check=True)
    return "data:video/mp4;base64," + base64.b64encode(open(out, "rb").read()).decode()


def shots(folder, prefix, width):
    d = os.path.join(A, "screenshots", folder)
    if not os.path.isdir(d):
        return ""
    files = sorted(f for f in os.listdir(d) if f.endswith(".png"))
    return "".join(f'<img class="shot {prefix}" src="{jpeg(os.path.join(d, f), width)}" alt="{f}">' for f in files)


def chars(s):
    return f'<span class="n">{len(s)}</span>'


name, sub = read("name.txt"), read("subtitle.txt")
promo, kw = read("promotional_text.txt"), read("keywords.txt")
desc = read("description.txt")
whats = read("whats_new.txt")
iap_n, iap_d = read("iap_display_name.txt"), read("iap_description.txt")
icon = jpeg(os.path.join(A, "..", "..", "assets", "icon-1024.png"), 240, 90)

videos = []
for f, w, label in [("iphone-6.9-preview.mp4", 444, "iPhone 6.9\" preview"), ("ipad-13-preview.mp4", 800, "iPad 13\" preview")]:
    p = os.path.join(A, "previews", f)
    if os.path.exists(p):
        poster = p.replace(".mp4", "-poster.png")
        pst = jpeg(poster, w) if os.path.exists(poster) else ""
        dur = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p],
                             capture_output=True, text=True).stdout.strip()
        videos.append(f'''<figure class="vid {'pad' if 'ipad' in f else 'phone'}">
  <video controls playsinline muted loop preload="metadata" poster="{pst}" src="{small_video(p, w)}"></video>
  <figcaption>{label}, {float(dur):.0f} s. Poster frame is the still you see first.</figcaption></figure>''')

desc_html = "".join(
    f"<h4>{html.escape(p)}</h4>" if p.isupper() else f"<p>{html.escape(p).replace(chr(10), '<br>')}</p>"
    for p in [x for block in desc.split("\n\n") for x in ([block] if not block.split("\n")[0].isupper()
              else [block.split("\n")[0], "\n".join(block.split("\n")[1:])])] if p)

page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>TileCam store page</title>
<style>
:root {{ color-scheme: dark; }}
* {{ box-sizing: border-box; }}
body {{ margin: 0; background: #07090d; color: #fff; font: 16px/1.5 -apple-system, system-ui, Roboto, sans-serif; }}
main {{ max-width: 760px; margin: 0 auto; padding: 20px 16px 60px; }}
.hero {{ display: flex; gap: 16px; align-items: center; margin: 8px 0 20px; }}
.hero img {{ width: 84px; height: 84px; border-radius: 20px; box-shadow: 0 0 0 1px #ffffff22; }}
.hero h1 {{ font-size: 24px; margin: 0; line-height: 1.15; }}
.hero .sub {{ color: #ffffffa0; margin-top: 2px; }}
.hero .meta {{ color: #34c759; font-size: 13px; margin-top: 6px; font-weight: 600; }}
h2 {{ font-size: 13px; letter-spacing: .12em; text-transform: uppercase; color: #ffffff80; margin: 34px 0 10px; }}
.row {{ display: flex; gap: 10px; overflow-x: auto; padding-bottom: 8px; scroll-snap-type: x mandatory; }}
.row img {{ scroll-snap-align: start; border-radius: 14px; flex: none; }}
.shot.phone {{ width: 46vw; max-width: 240px; }}
.shot.pad {{ width: 86vw; max-width: 560px; }}
.shot.watch {{ width: 38vw; max-width: 190px; border-radius: 28px; }}
.vid {{ margin: 0 0 18px; }}
.vid video {{ width: 100%; border-radius: 16px; background: #000; display: block; }}
.vid.phone video {{ max-width: 340px; }}
figcaption {{ color: #ffffff80; font-size: 13px; margin-top: 6px; }}
.card {{ background: #ffffff0d; border: 1px solid #ffffff1f; border-radius: 16px; padding: 14px 16px; margin: 10px 0; }}
.card b {{ display: block; font-size: 12px; letter-spacing: .08em; text-transform: uppercase; color: #ffffff80; margin-bottom: 4px; }}
.n {{ float: right; color: #ffffff60; font-size: 12px; font-variant-numeric: tabular-nums; }}
.opt {{ color: #ffffffb0; margin-top: 8px; font-size: 15px; }}
.opt i {{ color: #34c759; font-style: normal; font-weight: 600; }}
.desc h4 {{ font-size: 13px; letter-spacing: .06em; margin: 16px 0 2px; color: #ffffffd0; }}
.desc p {{ margin: 0 0 8px; color: #ffffffc0; }}
code {{ font: 14px ui-monospace, monospace; word-break: break-all; color: #ffffffd0; }}
.note {{ color: #ffffffa0; font-size: 14px; }}
.note li {{ margin-bottom: 6px; }}
</style></head><body><main>
<div class="hero"><img src="{icon}" alt=""><div>
  <h1>{html.escape(name)}</h1><div class="sub">{html.escape(sub)}</div>
  <div class="meta">Free · Watch Unlock $4.99 · iPhone, iPad, Apple Watch</div></div></div>

<h2>App previews</h2>
{''.join(videos) or '<p class="note">Previews not ready yet.</p>'}

<h2>iPhone 6.9" screenshots</h2><div class="row">{shots('iphone-6.9', 'phone', 480)}</div>
<h2>iPad 13" screenshots</h2><div class="row">{shots('ipad-13', 'pad', 1000)}</div>
<h2>Apple Watch screenshots</h2><div class="row">{shots('watch-ultra', 'watch', 380)}</div>

<h2>Name and subtitle</h2>
<div class="card"><b>App name {chars(name)}</b>{html.escape(name)}
  <div class="opt"><i>Option:</i> keep "TileCam · Camera Wall"</div></div>
<div class="card"><b>Subtitle {chars(sub)}</b>{html.escape(sub)}
  <div class="opt"><i>Option B:</i> "All your cameras, one grid" (26)</div></div>

<h2>Promotional text</h2>
<div class="card"><b>Promotional text {chars(promo)}</b>{html.escape(promo)}</div>

<h2>Description</h2>
<div class="card"><b>First line, option B</b>Turn your go2rtc server into one live grid of every camera you own.</div>
<div class="card desc"><b>Description {chars(desc)}</b>{desc_html}</div>

<h2>Keywords, What's New, Watch Unlock</h2>
<div class="card"><b>Keywords {chars(kw)}</b><code>{html.escape(kw)}</code></div>
<div class="card"><b>What's New {chars(whats)}</b>{html.escape(whats)}
  <div class="opt">App Store Connect hides this on a first version, so it may stay empty for 1.0.</div></div>
<div class="card"><b>Watch Unlock name {chars(iap_n)}</b>{html.escape(iap_n)}</div>
<div class="card"><b>Watch Unlock description {chars(iap_d)}</b>{html.escape(iap_d)}</div>

<h2>Worth knowing</h2>
<ul class="note">
<li>Every tile is zoomed to fill, as you get by pinching. The app itself is unchanged.</li>
<li>Only the six demo clips appear, from tilecam-demo.thenairn.com.</li>
<li>The website says "two-way audio"; the app is listen only, so the store copy says listen only.</li>
<li>No Mac in this copy until the Mac app ships.</li>
<li>Picture in Picture is not shown: the simulator cannot start it.</li>
<li>On your yes, these replace all iPhone and iPad screenshots in App Store Connect and add the Watch set. Nothing is uploaded yet.</li>
</ul>
</main></body></html>"""
open(OUT, "w").write(page)
print(OUT, os.path.getsize(OUT) // 1024, "KB")
