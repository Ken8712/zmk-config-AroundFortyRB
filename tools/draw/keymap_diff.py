#!/usr/bin/env python3
"""前と後のキーマップで変わったキーを md の表にする。

使い方: keymap_diff.py <前の keymap> <後の keymap>
表: | レイヤー | キー | 押し方 | 前 | 後 |（押し方は後の物）
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "tests", "keymap-same"))
from compare import parse  # noqa: E402

with open(os.path.join(HERE, "names.json"), encoding="utf-8") as f:
    NAMES = json.load(f)


def key_name(pos):
    return "レイヤー全体" if pos is None else NAMES[str(pos)]


def split_binding(b, layer_names=None):
    """(タップ, ホールド)。ホールドが無ければ None。"""
    t = b.split()
    if not t or t[0] == "&trans":
        return ("透過", None) if t else ("", None)
    # タップが先・ホールドが後: &lt <layer> <tap> / &lt_to_layer_0 <layer> <tap>
    if (t[0] == "&lt" or re.match(r"^&lt_to_layer_\d+$", t[0])) and len(t) >= 3:
        n = t[1].strip("()")
        name = layer_names[int(n)] if layer_names and n.isdigit() and int(n) < len(layer_names) else n
        return (" ".join(t[2:]), "レイヤー " + name)
    # ホールドが先: &mt <hold> <tap> / &mt_shift <hold> <tap>
    if t[0].startswith("&mt") and len(t) >= 3:
        return (" ".join(t[2:]), t[1])
    if t[0] == "&kp":
        return (" ".join(t[1:]), None)
    return (b, None)


# 図・凡例で使う短い呼び方（ここだけ。無い物は元の記号のまま出す）
FRIENDLY = {
    "SINGLE_QUOTE": "'", "SEMICOLON": ";", "COMMA": ",", "PERIOD": ".", "SLASH": "/", "MINUS": "-",
    "LANGUAGE_1": "かな", "LANGUAGE_2": "英数", "BACKSPACE": "BS", "ENTER": "Enter", "SPACE": "Space",
    "PAGE_UP": "PgUp", "PAGE_DOWN": "PgDn",
    "LEFT_SHIFT": "Shift", "RIGHT_SHIFT": "Shift", "LSHIFT": "Shift", "RSHIFT": "Shift",
    "LCTRL": "Ctrl", "LEFT_CTRL": "Ctrl", "LALT": "Alt", "LEFT_ALT": "Alt",
    "LGUI": "Win", "LWIN": "Win", "LEFT_WIN": "Win", "LEFT_GUI": "Win", "LCOMMAND": "Cmd", "LEFT_COMMAND": "Cmd",
    "&trans": "透過", "&bootloader": "bootloader",
}


def friendly_parts(b, layer_names=None):
    """(主な表示, ホールドの表示 or None)。短い呼び方に直す。切り捨てはしない。"""
    m = re.match(r"^&bt\s+BT_SEL\s+(\d+)$", b.strip()) or re.match(r"^&bt_sel(\d+)$", b.strip())
    if m:
        return ("BT " + m.group(1), None)
    if re.match(r"^&bt\s+BT_CLR$", b.strip()):
        return ("BT 消去", None)
    tap, hold = split_binding(b, layer_names)
    tap = FRIENDLY.get(tap, FRIENDLY.get(b.strip(), tap) if tap == b else tap)
    if hold is not None:
        hold = "→" + hold[len("レイヤー "):] if hold.startswith("レイヤー ") else FRIENDLY.get(hold, hold)
    return (tap, hold)


def describe(b, layer_names=None):
    tap, hold = friendly_parts(b, layer_names)
    return tap if hold is None else "%s（押したまま %s）" % (tap, hold)


def how(b, layer_names=None):
    tap, hold = split_binding(b, layer_names)
    if hold is None:
        return "押す: " + tap
    return "押す: %s／押したまま: %s" % (tap, hold)


def _layers(x):
    """parse() の戻り（タプル）なら layers を取り出す。layers の一覧（list）はそのまま。"""
    return x[0] if isinstance(x, tuple) else x


def diff_layers(before, after):
    """before・after は parse() の戻りか layers の一覧。変わったキーの一覧を返す。"""
    bl, al = _layers(before), _layers(after)
    out = []
    a_by, b_by = dict(al), dict(bl)
    for name, bb in bl:
        ab = a_by.get(name)
        if ab is None:
            out.append({"layer": name, "pos": None, "before": "（レイヤーあり）", "after": "（レイヤーが消えた）"})
            continue
        for i in range(max(len(bb), len(ab))):
            x = bb[i] if i < len(bb) else "（キー無し）"
            y = ab[i] if i < len(ab) else "（キー無し）"
            if x != y:
                out.append({"layer": name, "pos": i, "before": x, "after": y})
    for name, _ in al:
        if name not in b_by:
            out.append({"layer": name, "pos": None, "before": "（レイヤー無し）", "after": "（レイヤーが増えた）"})
    return out


def table(before, after):
    rows = diff_layers(before, after)
    if not rows:
        return "変わったキーはありません\n"
    names = [n for n, _ in _layers(after)]
    lines = ["| レイヤー | キー | 押し方 | 前 | 後 |", "|---|---|---|---|---|"]
    for r in rows:
        if r["pos"] is None:
            h = ""
        elif r["before"] == r["after"]:
            h = how(r["after"], names)
        else:
            h = "前 %s → 後 %s" % (how(r["before"], names), how(r["after"], names))
        lines.append("| %s | %s | %s | `%s` | `%s` |" % (
            r["layer"], key_name(r["pos"]), h, r["before"], r["after"]))
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) != 3:
        print("使い方: keymap_diff.py <前の keymap> <後の keymap>", file=sys.stderr)
        return 1
    sys.stdout.write(table(parse(sys.argv[1]), parse(sys.argv[2])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
