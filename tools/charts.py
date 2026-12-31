#!/usr/bin/env python3
"""Draws the charts of the README from docs/measurements.json, for light and dark mode."""
import json, pathlib
from xml.sax.saxutils import escape

root = pathlib.Path(__file__).resolve().parent.parent
data = json.loads((root / "docs/measurements.json").read_text())
MODES = {
    "light": dict(surface="#ffffff", ink="#191919", soft="#666666", grid="#e3e3e3", one="#257de0", two="#f47230", m5="#00b894", m2="#f2a600"),
    "dark": dict(surface="#191919", ink="#efefef", soft="#9c9c9c", grid="#383838", one="#338ced", two="#e76624", m5="#00a888", m2="#d28e05"),
}
LEFT, RIGHT, WIDTH, BAR = 250, 70, 760, 18


def text(x, y, words, color, size=14, weight=400, anchor="start"):
    return (f'<text x="{x}" y="{y}" fill="{color}" font-size="{size}" font-weight="{weight}" '
            f'text-anchor="{anchor}">{escape(words)}</text>')


def bar(x, y, width, color):
    """A bar that is square at the start and has round corners at its end."""
    if not width:
        return ""
    if width < 4:
        return f'<rect x="{x}" y="{y}" width="{max(width, 1):.1f}" height="{BAR}" fill="{color}"/>'
    return (f'<path d="M{x} {y}h{width - 4:.1f}a4 4 0 0 1 4 4v{BAR - 8}a4 4 0 0 1 -4 4H{x}z" fill="{color}"/>')


def chart(name, title, note, groups, top, ticks, unit, legend):
    """groups: (label, [(value, words, color key)]). One file for each mode."""
    for mode, c in MODES.items():
        out, y = [text(24, 34, title, c["ink"], 17, 600), text(24, 56, note, c["soft"], 13)], 78
        if legend:
            x = 24
            for key, words in legend:
                out += [f'<rect x="{x}" y="{y - 1}" width="12" height="12" rx="3" fill="{c[key]}"/>',
                        text(x + 18, y + 10, words, c["ink"], 13)]
                x += 40 + 7 * len(words)
            y += 30
        start, scale, body = y, (WIDTH - LEFT - RIGHT) / top, []
        for label, bars in groups:
            height = len(bars) * (BAR + 2)
            body.append(text(LEFT - 12, y + height / 2 + 4, label, c["ink"], 14, 400, "end"))
            for value, words, key in bars:
                body += [bar(LEFT, y, value * scale, c[key]),
                         text(LEFT + value * scale + 8, y + 14, words, c["ink"], 13, 600)]
                y += BAR + 2
            y += 18
        for tick in ticks:
            x = LEFT + tick * scale
            out += [f'<path d="M{x:.1f} {start - 6}V{y - 8}" stroke="{c["grid"]}"/>',
                    text(f"{x:.1f}", y + 10, f"{tick:g}{unit}", c["soft"], 12, 400, "middle")]
        height = y + 26
        says = title + ". " + ". ".join(f"{g}: " + ", ".join(w for _, w, _ in b) for g, b in groups)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{WIDTH}" height="{height}" viewBox="0 0 {WIDTH} {height}" '
               f'role="img" aria-label="{escape(says)}" font-family="-apple-system, Segoe UI, Helvetica, Arial, sans-serif">'
               f'<rect width="{WIDTH}" height="{height}" rx="8" fill="{c["surface"]}"/>' + "".join(out + body) + "</svg>\n")
        (root / f"docs/images/{name}-{mode}.svg").write_text(svg)


chart("right", "How often it found the right thing", "Share of requests, made-up windows, one run",
      [(r["what"], [(100 * r["names"] / r["of"], f'{100 * r["names"] / r["of"]:.0f}%' if r["names"] else "can't see them", "one"),
                    (100 * r["picture"] / r["of"], f'{100 * r["picture"] / r["of"]:.0f}%', "two")]) for r in data["right"]],
      100, [0, 25, 50, 75, 100], "%", [("one", "Gemma with the names (in the app)"), ("two", "Vision model with a picture (a test)")])

chart("macs", "Gemma picks one thing from a window", "Seconds, 38 made-up requests, average of two runs on each Mac",
      [(r["what"], [(r[k], f"{r[k]:.1f} s", k) for k in ("m5", "m2")]) for r in data["pick"]],
      2, [0, 0.5, 1, 1.5, 2], " s", [("m5", "M5 Max, 128 GB"), ("m2", "M2 Pro, 32 GB")])

chart("try", "From the end of a sentence to the click", f'Seconds, real Safari and Gmail, {data["mac"]}, one or two tries each',
      [(r["what"], [(r["seconds"], f'{r["seconds"]:.2f} s' if r["seconds"] < 0.1 else f'{r["seconds"]:.1f} s', "one")]) for r in data["try"]],
      1.5, [0, 0.5, 1, 1.5], " s", None)
