import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(ROOT, "tools", "draw"))
import keymap_diff  # noqa: E402
from keymap_diff import diff_layers, key_name, how  # noqa: E402

TOOL = os.path.join(ROOT, "tools", "draw", "keymap_diff.py")
DRAW = os.path.join(ROOT, "tools", "draw", "draw.sh")


def keymap(pos20):
    keys = ["&kp A"] * 42
    keys[20] = pos20
    return """/ {
    keymap {
        compatible = "zmk,keymap";
        windows {
            bindings = <%s>;
        };
    };
};
""" % " ".join(keys)


def write(text):
    f = tempfile.NamedTemporaryFile("w", suffix=".keymap", delete=False, encoding="utf-8")
    f.write(text)
    f.close()
    return f.name


class T(unittest.TestCase):
    def setUp(self):
        self.files = []

    def tearDown(self):
        for f in self.files:
            os.unlink(f)

    def km(self, b):
        p = write(keymap(b))
        self.files.append(p)
        return p

    def test_reports_changed_key(self):
        a, b = self.km("&kp Z"), self.km("&mt_shift LEFT_SHIFT Z")
        rows = diff_layers(keymap_diff.parse(a), keymap_diff.parse(b))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["layer"], "windows")
        self.assertEqual(key_name(rows[0]["pos"]), "Z のキー")
        out = subprocess.run([sys.executable, TOOL, a, b], capture_output=True, text=True).stdout
        self.assertIn("| windows | Z のキー |", out)

    def test_names_thumb_and_fn(self):
        self.assertEqual(key_name(31), "FnL1")
        self.assertEqual(key_name(32), "FnL2")
        names = json.load(open(os.path.join(ROOT, "tools", "draw", "names.json"), encoding="utf-8"))
        self.assertEqual(len(names), 42)
        for pos, want in {"34": "L1", "35": "L2", "36": "L3", "39": "R1", "37": "R2",
                          "25": "LM", "38": "RM", "40": "FnR1", "41": "FnR2"}.items():
            self.assertEqual(key_name(int(pos)), want)

    def test_no_change_message(self):
        a = self.km("&kp Z")
        r = subprocess.run([sys.executable, TOOL, a, a], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0)
        self.assertIn("変わったキーはありません", r.stdout)

    def test_hold_tap_split(self):
        self.assertEqual(how("&mt LEFT_SHIFT Z"), "押す: Z／押したまま: LEFT_SHIFT")
        a, b = self.km("&kp Z"), self.km("&mt LEFT_SHIFT Z")
        out = subprocess.run([sys.executable, TOOL, a, b], capture_output=True, text=True).stdout
        self.assertIn("押す: Z／押したまま: LEFT_SHIFT", out)

    def test_how_both_when_changed(self):
        a, b = self.km("&kp Z"), self.km("&mt LEFT_SHIFT Z")
        out = subprocess.run([sys.executable, TOOL, a, b], capture_output=True, text=True).stdout
        self.assertIn("前 押す: Z → 後 押す: Z／押したまま: LEFT_SHIFT", out)

    def test_missing_layer_and_length_reported(self):
        before = [("windows", ["&kp A"] * 3), ("mouse", ["&kp B"])]
        after = [("windows", ["&kp A"] * 2)]
        rows = diff_layers(before, after)
        self.assertEqual([(r["layer"], r["pos"]) for r in rows], [("windows", 2), ("mouse", None)])
        self.assertIn("消えた", rows[1]["after"])

    def test_label_not_truncated_in_svg(self):
        import render
        keys = render.physical(os.path.join(ROOT, "config", "boards", "shields", "AroundForty-RB", "AroundForty-RB.dtsi"))
        long = "ABCDEFGHIJKLMNOPQRST"
        before = [("windows", ["&kp A"] * 42)]
        after = [("windows", ["&kp A"] * 41 + ["&kp " + long])]
        out = render.svg(before, after, keys)
        import re
        bold = "".join(re.findall(r'fill="#000" font-weight="bold">([^<]*)<', out))  # 変わったキーの文字（折り返しは連結）
        self.assertIn(long, bold)  # 8 文字で切られず丸ごと入っている
        self.assertIn(long, out.split('rx="8"')[0])  # 凡例にも丸ごと
        # 短い呼び方: BT 0〜4 は別の表示、LANGUAGE_1/2 は かな/英数
        f = keymap_diff.friendly_parts
        self.assertEqual(len({f("&bt BT_SEL %d" % i)[0] for i in range(5)}), 5)
        self.assertEqual((f("&kp LANGUAGE_1")[0], f("&kp LANGUAGE_2")[0]), ("かな", "英数"))
        self.assertEqual(f("&lt 4 SPACE", ["a", "b", "c", "d", "mouse"]), ("Space", "→mouse"))

    def test_no_svg_when_only_layers_renamed(self):
        import render
        keys = render.physical(os.path.join(ROOT, "config", "boards", "shields", "AroundForty-RB", "AroundForty-RB.dtsi"))
        before = [("old", ["&kp A"] * 42)]
        after = [("new", ["&kp A"] * 42)]
        self.assertEqual(len(diff_layers(before, after)), 2)  # 表には出る
        self.assertIsNone(render.svg(before, after, keys))
        a = self.km("&kp Z")
        with tempfile.TemporaryDirectory() as d:
            b = os.path.join(d, "b.keymap")
            open(b, "w", encoding="utf-8").write(open(a, encoding="utf-8").read().replace("windows {", "other {"))
            svgp = os.path.join(d, "k.svg")
            dtsi = os.path.join(ROOT, "config", "boards", "shields", "AroundForty-RB", "AroundForty-RB.dtsi")
            r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "draw", "render.py"), a, b, dtsi, svgp],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0)
            self.assertIn("png は作らない", r.stderr)
            self.assertNotIn("png は作らない", r.stdout)
            self.assertFalse(os.path.exists(svgp))

    def test_usage(self):
        for cmd in ([sys.executable, TOOL], ["bash", DRAW]):
            r = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn("使い方", r.stderr)


if __name__ == "__main__":
    unittest.main()
