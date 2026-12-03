#!/usr/bin/env python3
"""前と後のキーマップで変わったキーを md の表にする。

使い方: keymap_diff.py <前の keymap> <後の keymap>
表: | レイヤー | キー | 押し方 | 前 | 後 |（押し方は後の物）
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "tests", "keymap-same"))
from compare import parse  # noqa: E402

with open(os.path.join(HERE, "names.json"), encoding="utf-8") as f:
    NAMES = json.load(f)


def key_name(pos):
    return NAMES[str(pos)]


def split_binding(b, layer_names=None):
    """(タップ, ホールド)。ホールドが無ければ None。"""
    t = b.split()
    if not t or t[0] == "&trans":
        return ("透過", None) if t else ("", None)
    # タップが先・ホールドが後: &lt <layer> <tap> / &lt_to_layer_0 <layer> <tap>
    if t[0] in ("&lt", "&lt_to_layer_0") and len(t) >= 3:
        n = t[1].strip("()")
        name = layer_names[int(n)] if layer_names and n.isdigit() and int(n) < len(layer_names) else n
        return (" ".join(t[2:]), "レイヤー " + name)
    # ホールドが先: &mt <hold> <tap> / &mt_shift <hold> <tap>
    if t[0].startswith("&mt") and len(t) >= 3:
        return (" ".join(t[2:]), t[1])
    if t[0] == "&kp":
        return (" ".join(t[1:]), None)
    return (b, None)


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
    a_by = dict(al)
    for name, bb in bl:
        ab = a_by.get(name)
        if ab is None:
            continue
        for i, (x, y) in enumerate(zip(bb, ab)):
            if x != y:
                out.append({"layer": name, "pos": i, "before": x, "after": y})
    return out


def table(before, after):
    rows = diff_layers(before, after)
    if not rows:
        return "変わったキーはありません\n"
    names = [n for n, _ in _layers(after)]
    lines = ["| レイヤー | キー | 押し方 | 前 | 後 |", "|---|---|---|---|---|"]
    for r in rows:
        lines.append("| %s | %s | %s | `%s` | `%s` |" % (
            r["layer"], key_name(r["pos"]), how(r["after"], names), r["before"], r["after"]))
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) != 3:
        print("使い方: keymap_diff.py <前の keymap> <後の keymap>", file=sys.stderr)
        return 1
    sys.stdout.write(table(parse(sys.argv[1]), parse(sys.argv[2])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
