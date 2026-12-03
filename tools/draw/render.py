#!/usr/bin/env python3
"""変わったキーのあるレイヤーだけ、前と後を縦に並べた SVG を作る。変わったキーは黄色。
物理の並びは dtsi の aroundforty_rb_physical_layout から読む。
（keymap-drawer の SVG は CSS 変数を使い cairosvg で崩れるので、素の SVG を自前で描く）
使い方: render.py <前の keymap> <後の keymap> <dtsi> <出力の svg>
"""
import os
import re
import sys
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from keymap_diff import parse, split_binding, diff_layers  # noqa: E402

FONT = "WenQuanYi Zen Hei, DejaVu Sans, sans-serif"
U = 0.5  # dtsi の 100 = 1 キー → 50px


def physical(dtsi):
    t = open(dtsi, encoding="utf-8").read()
    m = re.search(r"aroundforty_rb_physical_layout\s*:.*?keys(.*?);", t, flags=re.S)
    return [(int(x), int(y)) for x, y in
            re.findall(r"&key_physical_attrs\s+\d+\s+\d+\s+(-?\d+)\s+(-?\d+)", m.group(1))]


def short(s):
    return s.replace("LEFT_", "L").replace("RIGHT_", "R").replace("レイヤー ", "→")


def svg(before, after, keys):
    names = [n for n, _ in after]
    changed = {}
    for r in diff_layers(before, after):
        changed.setdefault(r["layer"], set()).add(r["pos"])
    b_by, a_by = dict(before), dict(after)
    maxx = max(x for x, _ in keys) * U + 50
    maxy = max(y for _, y in keys) * U + 50
    out, y0 = [], 0
    for name in names:
        if name not in changed:
            continue
        for tag, src in (("前", b_by), ("後", a_by)):
            out.append('<text x="4" y="%d" font-size="16" font-weight="bold">%s（%s）</text>' % (y0 + 18, escape(name), tag))
            y0 += 26
            for i, (kx, ky) in enumerate(keys):
                tap, hold = split_binding(src[name][i], names)
                fill = "#ffe066" if i in changed[name] else "#f4f4f4"
                x, y = kx * U + 2, ky * U + y0 + 2
                out.append('<rect x="%g" y="%g" width="46" height="46" rx="5" fill="%s" stroke="#888"/>' % (x, y, fill))
                out.append('<text x="%g" y="%g" font-size="9" text-anchor="middle">%s</text>' % (x + 23, y + 22, escape(short(tap)[:8])))
                if hold:
                    out.append('<text x="%g" y="%g" font-size="8" text-anchor="middle" fill="#555">%s</text>' % (x + 23, y + 38, escape(short(hold)[:9])))
            y0 += maxy + 16
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="%g" height="%d" font-family="%s">'
            '<rect width="100%%" height="100%%" fill="white"/>%s</svg>' % (maxx + 8, y0, FONT, "".join(out)))


def main():
    if len(sys.argv) != 5:
        print("使い方: render.py <前の keymap> <後の keymap> <dtsi> <出力の svg>", file=sys.stderr)
        return 1
    before, after = parse(sys.argv[1])[0], parse(sys.argv[2])[0]
    open(sys.argv[4], "w", encoding="utf-8").write(svg(before, after, physical(sys.argv[3])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
