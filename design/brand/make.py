"""Draws Fang, the Blood Drive mascot, and every launch image.
Run on a Mac: python3 design/brand/make.py   (needs Google Chrome, and internet for the font)"""
import pathlib, re, subprocess, tempfile
OUT = pathlib.Path(__file__).parent
APP = OUT.parent.parent / "voice/Sources/Fang/Art"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
RED, INK, BLUSH, WHITE = "#E0142F", "#2A0509", "#FFD3C9", "#FFFFFF"

BODY = "M560 120C590 250 806 400 806 622A294 294 0 0 1 218 622C218 430 420 330 560 120Z"
WING = "M250 560C170 470 90 450 40 470C70 500 80 530 76 566C110 556 136 566 150 596C180 584 210 596 236 640Z"

def eyes(dx=22, dy=6, r=82):
    return "".join(f'<circle cx="{x}" cy="560" r="{r}" fill="{WHITE}"/>'
                   f'<circle cx="{x+dx}" cy="{560+dy}" r="44" fill="{INK}"/>' for x in (412, 612))

def teeth(y, h=86):
    return "".join(f'<path d="M{x-40} {y}H{x+40}L{x} {y+h}Z" fill="{WHITE}"/>' for x in (444, 580))

FACES = {
    "idle": eyes() + f'<path d="M372 706H652C640 790 584 832 512 832S384 790 372 706Z" fill="{INK}"/>' + teeth(706),
    "listening": eyes(20, -26, 94) + teeth(722, 66)
        + f'<path d="M392 722H632" stroke="{INK}" stroke-width="26" stroke-linecap="round"/>',
    "talking": eyes() + f'<path d="M382 690H642C660 800 600 872 512 872S364 800 382 690Z" fill="{INK}"/>' + teeth(690),
    "done": "".join(f'<path d="M{x-66} 580Q{x} 476 {x+66} 580" fill="none" stroke="{INK}" stroke-width="32" stroke-linecap="round"/>' for x in (412, 612))
        + f'<path d="M372 690H652C640 790 584 832 512 832S384 790 372 690Z" fill="{INK}"/>' + teeth(690),
}

def fang(face="idle", wings=True, tilt=0):
    w = "".join(f'<path transform="{t} rotate({tilt} 250 600)" d="{WING}" fill="{INK}"/>' for t in ("", "translate(1024 0) scale(-1 1)"))
    return (w if wings else "") + f'<path d="{BODY}" fill="{RED}"/>' + FACES[face]

POSES = {"idle": 0, "listening": 24, "talking": -8, "done": 34}   # wing angle for each face

def svg(body, attrs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" {attrs}>{body}</svg>'

def icon(small=False):
    # Mac icon grid: an 824 px tile centered in 1024. Wings turn to noise at 32 px and below.
    k = 0.98 if small else 0.8
    return svg(f'<rect x="100" y="100" width="824" height="824" rx="185" fill="{BLUSH}"/>'
               f'<g transform="translate(512 512) scale({k}) translate(-512 -518)">{fang(wings=not small)}</g>')

def shoot(html, w, h, name, scale=1):
    page = f'''<meta charset="utf-8"><link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Bagel+Fat+One&display=block">
<style>*{{box-sizing:border-box}}body{{margin:0;width:{w}px;height:{h}px;background:{BLUSH};color:{INK};display:flex;align-items:center;justify-content:center;overflow:hidden;font:500 28px system-ui}}
b{{font:400 100px/1 'Bagel Fat One';white-space:nowrap;display:block}}svg{{flex:none}}</style>{html}'''
    with tempfile.TemporaryDirectory() as t:
        f = pathlib.Path(t, "p.html"); f.write_text(page)
        subprocess.run([CHROME, "--headless", f"--user-data-dir={t}/c", "--hide-scrollbars", f"--force-device-scale-factor={scale}",
                        f"--window-size={w},{h}", "--virtual-time-budget=5000", f"--screenshot={OUT/name}", f"file://{f}"],
                       check=True, capture_output=True)

def small(body):
    # For the app, where Fang is about as large as a mouse cursor. The white edge keeps him visible on dark windows.
    edge = f'stroke="{WHITE}" stroke-width="44" stroke-linejoin="round"'
    return svg(f'<g {edge}>{re.sub("<circle.*", "", body)}</g>{body}')

def small_art():
    # Separate parts, because the app moves the wings itself.
    (APP / "wing.svg").write_text(small(f'<path d="{WING}" fill="{INK}"/>'))
    for face in ("idle", "talking"):
        (APP / f"{face}.svg").write_text(small(fang(face, wings=False)))

LINE = "Presses Mac buttons by name.<br>Never moves your mouse."

if __name__ == "__main__":
    for face, tilt in POSES.items():
        (OUT / f"fang-{face}.svg").write_text(svg(fang(face, tilt=tilt)))
    small_art()
    (OUT / "icon.svg").write_text(icon()); (OUT / "icon-small.svg").write_text(icon(True))
    with tempfile.TemporaryDirectory(suffix=".iconset") as t:
        for pt in (16, 32, 128, 256, 512):
            for m in (1, 2):
                px, src = pt * m, "icon-small.svg" if pt * m <= 32 else "icon.svg"
                subprocess.run(["rsvg-convert", "-w", str(px), str(OUT / src), "-o", f"{t}/icon_{pt}x{pt}{'@2x' if m == 2 else ''}.png"], check=True)
        subprocess.run(["iconutil", "-c", "icns", t, "-o", str(OUT / "AppIcon.icns")], check=True)
    row = lambda s, f, p: (f'{svg(fang(), f"width={s} height={s}")}<div style="margin-left:{s//9}px"><b style="font-size:{f}px">Blood Drive</b>'
                           f'<div style="font-size:{p}px;line-height:1.35;margin-top:{p*2//3}px">{LINE}</div></div>')
    shoot(row(300, 112, 28), 1280, 400, "readme-header.png", 2)
    shoot(row(440, 118, 34), 1280, 640, "social-preview.png")
    shoot(row(640, 180, 50), 1920, 1080, "video-title-wide.png")
    shoot(f'<div style="text-align:center">{svg(fang("talking", tilt=-8), "width=760 height=760")}<b style="font-size:168px;margin-top:20px">Blood Drive</b>'
          f'<div style="font-size:44px;line-height:1.35;margin-top:32px">{LINE}</div></div>', 1080, 1350, "video-title-tall.png")
