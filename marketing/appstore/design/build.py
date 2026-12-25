#!/usr/bin/env python3
"""Builds one HTML page per App Store screenshot from shots.json and the raw
simulator captures, ready for render.mjs to turn into exact-size PNGs.

    python3 build.py <raw dir> <out dir>

<raw dir> holds iphone/, ipad/ and watch/ folders of raw captures.
Stdlib only. Type is Inter (SIL OFL, fonts/LICENSE.txt), colours follow the app:
black glass, white text with opacity for hierarchy, green for live.
"""
import json, os, sys, html

HERE = os.path.dirname(os.path.abspath(__file__))

CANVAS = {"iphone": (1320, 2868), "ipad": (2752, 2064)}

FONTS = """
@font-face { font-family: InterDisplay; font-weight: 500; src: url('{f}/InterDisplay-Medium.woff2'); }
@font-face { font-family: InterDisplay; font-weight: 600; src: url('{f}/InterDisplay-SemiBold.woff2'); }
@font-face { font-family: InterDisplay; font-weight: 700; src: url('{f}/InterDisplay-Bold.woff2'); }
@font-face { font-family: Inter; font-weight: 400; src: url('{f}/Inter-Regular.woff2'); }
@font-face { font-family: Inter; font-weight: 500; src: url('{f}/Inter-Medium.woff2'); }
@font-face { font-family: Inter; font-weight: 600; src: url('{f}/Inter-SemiBold.woff2'); }
"""

BASE_CSS = """
* { margin: 0; padding: 0; box-sizing: border-box; }
html, body { width: {W}px; height: {H}px; overflow: hidden; background: #07090d; }
body {
  position: relative; color: #fff; font-family: Inter, sans-serif;
  -webkit-font-smoothing: antialiased;
  background:
    radial-gradient({gw}px {gh}px at 50% {gy}px, {accent}26, transparent 70%),
    radial-gradient(140% 60% at 50% -10%, rgba(255,255,255,0.07), transparent 60%),
    linear-gradient(180deg, #0d1118 0%, #07090d 55%, #050608 100%);
}
.grain { position: absolute; inset: 0; opacity: .5; mix-blend-mode: overlay; pointer-events: none;
  background-image: url("data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='240' height='240'><filter id='n'><feTurbulence type='fractalNoise' baseFrequency='.9' numOctaves='2'/><feColorMatrix values='0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 .05 0'/></filter><rect width='100%' height='100%' filter='url(%23n)'/></svg>"); }
.copy { position: absolute; left: 0; right: 0; text-align: center; padding: 0 {px}px; }
.kicker { display: inline-flex; align-items: center; gap: {kg}px; font: 600 {ks}px/1 Inter; letter-spacing: .14em;
  text-transform: uppercase; color: rgba(255,255,255,.62); }
.kicker i { width: {kd}px; height: {kd}px; border-radius: 50%; background: {accent}; box-shadow: 0 0 {kd}px {accent}; }
h1 { font: 700 {hs}px/1.02 InterDisplay; letter-spacing: -0.025em; margin-top: {hm}px; }
p.sub { font: 400 {ss}px/1.32 Inter; color: rgba(255,255,255,.6); margin: {sm}px auto 0; max-width: {sw}px; }

.device { position: absolute; background: #1b1d22; border-radius: {fr}px; padding: {bz}px;
  box-shadow: 0 0 0 {rim}px #3a3d44, 0 0 0 {rim2}px #0b0c0e, 0 {sh}px {sb}px rgba(0,0,0,.65), 0 0 {gl}px {accent}22; }
.device .screen { position: relative; width: 100%; height: 100%; border-radius: {sr}px; overflow: hidden; background: #000; }
.device .screen img { width: 100%; height: 100%; object-fit: cover; display: block; }
.island { position: absolute; left: 50%; transform: translateX(-50%); background: #000; border-radius: 999px; z-index: 3; }

.watch { position: absolute; z-index: 5; }
.watch .case { position: absolute; inset: 0; border-radius: {wr}px; background: linear-gradient(145deg, #6b6e75, #2a2c31 45%, #4b4e55);
  box-shadow: 0 {wsh}px {wsb}px rgba(0,0,0,.7); }
.watch .face { position: absolute; border-radius: {wfr}px; overflow: hidden; background: #000; }
.watch .face img { width: 100%; height: 100%; object-fit: cover; display: block; }
.watch .band { position: absolute; left: 14%; right: 14%; background: linear-gradient(90deg, #15171b, #2a2d33 50%, #15171b); z-index: -1; }
.watch .crown { position: absolute; background: linear-gradient(90deg, #4b4e55, #8a8d94); border-radius: 8px; }

.flow { position: absolute; display: flex; align-items: center; justify-content: center; gap: {fg}px; left: 0; right: 0; }
.node { display: flex; flex-direction: column; align-items: center; gap: {ng}px; font: 500 {nf}px/1.2 Inter; color: rgba(255,255,255,.7); text-align: center; }
.node .tile { width: {nt}px; height: {nt}px; border-radius: {ntr}px; background: rgba(255,255,255,.06); border: 2px solid rgba(255,255,255,.15);
  display: flex; align-items: center; justify-content: center; }
.node .tile svg { width: 55%; height: 55%; }
.arrow { width: {aw}px; height: 3px; background: linear-gradient(90deg, rgba(255,255,255,.1), {accent}); position: relative; margin-bottom: {am}px; }
.arrow:after { content: ''; position: absolute; right: -2px; top: -7px; border: 8px solid transparent; border-left: 12px solid {accent}; }
.checks { position: absolute; left: 0; right: 0; display: flex; justify-content: center; gap: {cg}px; }
.check { display: flex; align-items: center; gap: {cig}px; font: 500 {cf}px/1 Inter; color: rgba(255,255,255,.85); }
.check b { width: {cd}px; height: {cd}px; border-radius: 50%; background: {accent}22; color: {accent}; display: inline-flex; align-items: center; justify-content: center; font-size: {cdf}px; }
"""

CAM_SVG = """<svg viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="2.5" y="6.5" width="13" height="11" rx="2.5"/><path d="M15.5 10.5l5-3v9l-5-3"/></svg>"""
SERVER_SVG = """<svg viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="1.6" stroke-linecap="round"><rect x="3.5" y="4" width="17" height="6.5" rx="2"/><rect x="3.5" y="13.5" width="17" height="6.5" rx="2"/><circle cx="7.5" cy="7.25" r=".9" fill="white"/><circle cx="7.5" cy="16.75" r=".9" fill="white"/></svg>"""
GRID_SVG = """<svg viewBox="0 0 24 24" fill="white"><rect x="3.5" y="3.5" width="7.6" height="7.6" rx="2"/><rect x="12.9" y="3.5" width="7.6" height="7.6" rx="2"/><rect x="3.5" y="12.9" width="7.6" height="7.6" rx="2"/><rect x="12.9" y="12.9" width="7.6" height="7.6" rx="2" fill="none" stroke="white" stroke-width="1.6"/><circle cx="16.7" cy="16.7" r="1.7"/></svg>"""


def metrics(device):
    W, H = CANVAS[device]
    if device == "iphone":
        return dict(W=W, H=H, px=90, ks=40, kg=18, kd=16, hs=124, hm=34, ss=54, sm=30, sw=1080,
                    top=190, fr=170, bz=34, rim=3, rim2=7, sh=60, sb=140, gl=260, sr=136,
                    gw=1500, gh=1300, gy=1700,
                    wr=88, wfr=62, wsh=40, wsb=90,
                    fg=40, ng=22, nf=38, nt=190, ntr=48, aw=110, am=60, cg=60, cig=18, cf=42, cd=56, cdf=32)
    return dict(W=W, H=H, px=200, ks=40, kg=18, kd=16, hs=132, hm=30, ss=52, sm=26, sw=1900,
                top=150, fr=90, bz=40, rim=3, rim2=8, sh=60, sb=160, gl=300, sr=52,
                gw=2600, gh=1400, gy=1450,
                wr=88, wfr=62, wsh=40, wsb=90,
                fg=56, ng=22, nf=40, nt=200, ntr=50, aw=140, am=60, cg=80, cig=18, cf=44, cd=60, cdf=34)


def css(device, accent):
    m = metrics(device)
    m["accent"] = accent
    out = FONTS.replace("{f}", "fonts")
    c = BASE_CSS
    for k, v in m.items():
        c = c.replace("{%s}" % k, str(v))
    return out + c


def copy_block(s, m, top):
    return f"""<div class="copy" style="top:{top}px">
  <div class="kicker"><i></i>{html.escape(s['kicker'])}</div>
  <h1>{s['headline']}</h1>
  <p class="sub">{html.escape(s['sub'])}</p>
</div>"""


def phone(left, top, width, img, m, island=True):
    """iPhone 6.9" frame. Screen keeps the 1320x2868 capture aspect."""
    scr_w = width - 2 * m["bz"]
    scr_h = round(scr_w * 2868 / 1320)
    h = scr_h + 2 * m["bz"]
    k = scr_w / 440  # px per point
    isl = (f'<div class="island" style="top:{round(11*k)}px;width:{round(125*k)}px;height:{round(37*k)}px"></div>'
           if island else "")
    return f"""<div class="device" style="left:{left}px;top:{top}px;width:{width}px;height:{h}px">
  <div class="screen">{isl}<img src="{img}"></div></div>""", h


def ipad(left, top, width, img, m):
    """iPad 13" frame, landscape. Screen keeps the 2752x2064 aspect."""
    scr_w = width - 2 * m["bz"]
    scr_h = round(scr_w * 2064 / 2752)
    h = scr_h + 2 * m["bz"]
    return f"""<div class="device" style="left:{left}px;top:{top}px;width:{width}px;height:{h}px;border-radius:{m['fr']}px">
  <div class="screen" style="border-radius:{m['sr']}px"><img src="{img}"></div></div>""", h


def watch(left, top, face_w, img):
    """Apple Watch Ultra style case around a 422x514 capture."""
    face_h = round(face_w * 514 / 422)
    pad = round(face_w * 0.085)
    cw, ch = face_w + 2 * pad, face_h + 2 * pad
    band_h = round(ch * 0.45)
    return f"""<div class="watch" style="left:{left}px;top:{top}px;width:{cw}px;height:{ch}px">
  <div class="band" style="top:-{band_h}px;height:{band_h + 40}px;border-radius:30px 30px 0 0"></div>
  <div class="band" style="bottom:-{band_h}px;height:{band_h + 40}px;border-radius:0 0 30px 30px"></div>
  <div class="case" style="border-radius:{round(cw*0.23)}px"></div>
  <div class="crown" style="right:-{round(pad*0.55)}px;top:{round(ch*0.28)}px;width:{round(pad*0.8)}px;height:{round(ch*0.2)}px"></div>
  <div class="face" style="left:{pad}px;top:{pad}px;width:{face_w}px;height:{face_h}px;border-radius:{round(face_w*0.2)}px"><img src="{img}"></div>
</div>"""


def page(device, s, rawdir):
    m = metrics(device)
    W, H = m["W"], m["H"]
    raw = lambda name, dev=device: os.path.relpath(os.path.join(rawdir, dev, name), OUTDIR)
    parts = [copy_block(s, m, m["top"])]
    lay = s["layout"]
    if device == "iphone":
        dev_top = 800
        if lay == "device":
            d, _ = phone((W - 1060) // 2, dev_top, 1060, raw(s["raw"]), m)
            parts.append(d)
        elif lay == "watch-duo":
            d, _ = phone(70, dev_top + 40, 900, raw(s["raw"]), m)
            parts.append(d)
            parts.append(watch(760, 1700, 430, raw(s["watch"], "watch")))
        elif lay == "private":
            parts.append(flow(m, 760, s))
            parts.append(checks(m, 1130, ["No cloud", "No account", "No tracking"]))
            d, _ = phone((W - 900) // 2, 1330, 900, raw(s["raw"]), m)
            parts.append(d)
    else:
        dev_top = 560
        if lay == "device":
            d, _ = ipad((W - 2240) // 2, dev_top, 2240, raw(s["raw"]), m)
            parts.append(d)
        elif lay == "watch-duo":
            d, _ = ipad(150, dev_top, 2000, raw(s["raw"]), m)
            parts.append(d)
            parts.append(watch(1960, 1050, 470, raw(s["watch"], "watch")))
        elif lay == "private":
            parts.append(flow(m, 610, s))
            parts.append(checks(m, 960, ["No cloud", "No account", "No tracking"]))
            d, _ = ipad((W - 1900) // 2, 1120, 1900, raw(s["raw"]), m)
            parts.append(d)
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>{css(device, s['accent'])}</style></head>
<body><div class="grain"></div>
{''.join(parts)}
</body></html>"""


def flow(m, top, s):
    def node(svg, label):
        return f'<div class="node"><div class="tile">{svg}</div><div>{label}</div></div>'
    return f"""<div class="flow" style="top:{top}px">
  {node(CAM_SVG, 'Any RTSP or<br>ONVIF camera')}<div class="arrow"></div>
  {node(SERVER_SVG, 'go2rtc on<br>your server')}<div class="arrow"></div>
  {node(GRID_SVG, 'TileCam on<br>your device')}
</div>"""


def checks(m, top, items):
    return '<div class="checks" style="top:%dpx">%s</div>' % (
        top, "".join(f'<div class="check"><b>&#10003;</b>{html.escape(t)}</div>' for t in items))


if __name__ == "__main__":
    rawdir, OUTDIR = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    os.makedirs(OUTDIR, exist_ok=True)
    fonts_link = os.path.join(OUTDIR, "fonts")
    if not os.path.exists(fonts_link):
        os.symlink(os.path.join(HERE, "fonts"), fonts_link)
    spec = json.load(open(os.path.join(HERE, "shots.json")))
    jobs = []
    for device in ("iphone", "ipad"):
        for s in spec[device]:
            src = os.path.join(rawdir, device, s["raw"])
            if not os.path.exists(src):
                print(f"skip {device}/{s['id']}: no {s['raw']}")
                continue
            if s["layout"] == "watch-duo" and not os.path.exists(os.path.join(rawdir, "watch", s["watch"])):
                print(f"skip {device}/{s['id']}: no watch/{s['watch']}")
                continue
            name = f"{device}-{s['id']}"
            open(os.path.join(OUTDIR, name + ".html"), "w").write(page(device, s, rawdir))
            W, H = CANVAS[device]
            jobs.append({"html": name + ".html", "png": name + ".png", "w": W, "h": H})
    json.dump(jobs, open(os.path.join(OUTDIR, "jobs.json"), "w"), indent=1)
    print(f"{len(jobs)} pages")
