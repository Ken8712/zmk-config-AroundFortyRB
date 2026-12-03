#!/usr/bin/env python3
"""変わったキーのあるレイヤーだけ、前と後を縦に並べた SVG を作る。
変わったキーは黄色・太字、変わらないキーは薄い灰色。各レイヤーの頭に変わったキーの凡例。
文字は切り捨てず、キーに収まるよう縮小・2 行折りで出す（iPhone の Telegram で読める大きさ）。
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
from keymap_diff import parse, friendly_parts, describe, key_name, diff_layers  # noqa: E402

FONT = "WenQuanYi Zen Hei, DejaVu Sans, sans-serif"
U = 0.95    # dtsi の 100 = 1 キー → 95px
KEY = 91    # キーの 1 辺
MAIN_MAX, MAIN_MIN_1LINE, MAIN_MIN = 24, 13, 11
HOLD_MAX, HOLD_MIN_1LINE, HOLD_MIN = 16, 14, 9


def physical(dtsi):
    t = open(dtsi, encoding="utf-8").read()
    m = re.search(r"aroundforty_rb_physical_layout\s*:.*?keys(.*?);", t, flags=re.S)
    keys = re.findall(r"&key_physical_attrs\s+\d+\s+\d+\s+(-?\d+)\s+(-?\d+)", m.group(1)) if m else []
    if not keys:
        raise SystemExit("物理の並び（aroundforty_rb_physical_layout の keys）が %s から読めない" % dtsi)
    return [(int(x), int(y)) for x, y in keys]


def width(s, size):
    return sum(size * (1.0 if ord(c) > 0x2E80 else 0.6) for c in s)


def split2(s):
    cuts = [i + 1 for i, c in enumerate(s) if c in "_( " and 0 < i + 1 < len(s)]
    if not cuts:
        cuts = [len(s) // 2] if len(s) > 1 else []
    if not cuts:
        return [s]
    i = min(cuts, key=lambda k: max(k, len(s) - k))
    return [s[:i], s[i:]]


def fit(text, avail, size_max, min_1line, size_min):
    """(行の一覧, 文字の大きさ)。切り捨てない。"""
    for size in range(size_max, min_1line - 1, -1):
        if width(text, size) <= avail:
            return [text], size
    lines = split2(text)
    for size in range(size_max, size_min - 1, -1):
        if all(width(l, size) <= avail for l in lines):
            return lines, size
    size = min(avail / max(width(l, 1), 0.01) for l in lines)
    return lines, max(size, 5)


def text_el(x, y, size, lines, fill, bold=False):
    out = []
    for k, l in enumerate(lines):
        out.append('<text x="%g" y="%g" font-size="%g" text-anchor="middle" fill="%s"%s>%s</text>' % (
            x, y + k * size * 1.1, size, fill, ' font-weight="bold"' if bold else "", escape(l)))
    return "".join(out)


def svg(before, after, keys):
    names = [n for n, _ in after]
    changed = {}
    for r in diff_layers(before, after):
        if r["pos"] is not None:
            changed.setdefault(r["layer"], {})[r["pos"]] = r
    b_by, a_by = dict(before), dict(after)
    W = max(x for x, _ in keys) * U + KEY + 8
    H = max(y for _, y in keys) * U + KEY + 4
    out, y0 = [], 0
    for name in names:
        if name not in changed or name not in b_by:
            continue
        out.append('<text x="4" y="%d" font-size="26" font-weight="bold">%s</text>' % (y0 + 26, escape(name)))
        y0 += 36
        for pos, r in sorted(changed[name].items()):
            d0, d1 = describe(r["before"], names), describe(r["after"], names)
            line = "%s: %s → %s" % (key_name(pos), d0, d1)
            if d0 == d1:  # 見た目は同じで中身（マクロの置き換えなど）が違う
                line += "（%s → %s）" % (r["before"], r["after"])
            lines, size = fit(line, W - 8, 22, 14, 8)
            for k, l in enumerate(lines):
                out.append('<text x="4" y="%g" font-size="%g">%s</text>' % (y0 + 20 + k * size * 1.1, size, escape(l)))
            y0 += 26 + (len(lines) - 1) * size * 1.1
        y0 += 6
        for tag, src in (("前", b_by), ("後", a_by)):
            out.append('<text x="4" y="%d" font-size="22" font-weight="bold">%s（%s）</text>' % (y0 + 22, escape(name), tag))
            y0 += 32
            for i, (kx, ky) in enumerate(keys):
                if i >= len(src[name]):
                    continue
                tap, hold = friendly_parts(src[name][i], names)
                hit = i in changed[name]
                x, y = kx * U + 2, ky * U + y0 + 2
                out.append('<rect x="%g" y="%g" width="%d" height="%d" rx="8" fill="%s" stroke="%s" stroke-width="%d"/>' % (
                    x, y, KEY, KEY, "#ffe066" if hit else "#fafafa", "#c08000" if hit else "#ccc", 3 if hit else 1))
                col, hcol = ("#000", "#333") if hit else ("#aaa", "#bbb")
                avail = KEY - 8
                if hold:
                    ml, ms = fit(tap, avail, MAIN_MAX, MAIN_MIN_1LINE, MAIN_MIN)
                    hl, hs = fit(hold, avail, HOLD_MAX, HOLD_MIN_1LINE, HOLD_MIN)
                    out.append(text_el(x + KEY / 2, y + 8 + ms * 0.9, ms, ml, col, hit))
                    out.append(text_el(x + KEY / 2, y + KEY - 6 - (len(hl) - 1) * hs * 1.1, hs, hl, hcol))
                else:
                    ml, ms = fit(tap, avail, MAIN_MAX, MAIN_MIN_1LINE, MAIN_MIN)
                    top = y + KEY / 2 - (len(ml) - 1) * ms * 0.55 + ms * 0.35
                    out.append(text_el(x + KEY / 2, top, ms, ml, col, hit))
            y0 += H + 14
        y0 += 8
    if not out:
        return None  # キーの変わったレイヤーが無い（レイヤー全体の増減だけ）
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="%g" height="%d" font-family="%s">'
            '<rect width="100%%" height="100%%" fill="white"/>%s</svg>' % (W + 8, y0, FONT, "".join(out)))


def main():
    if len(sys.argv) != 5:
        print("使い方: render.py <前の keymap> <後の keymap> <dtsi> <出力の svg>", file=sys.stderr)
        return 1
    before, after = parse(sys.argv[1])[0], parse(sys.argv[2])[0]
    body = svg(before, after, physical(sys.argv[3]))
    if body is None:
        print("png は作らない: キーの変わったレイヤーが無い（レイヤー全体の増減だけ。表を見る）", file=sys.stderr)
        return 0
    open(sys.argv[4], "w", encoding="utf-8").write(body)
    return 0


if __name__ == "__main__":
    sys.exit(main())
