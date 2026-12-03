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

    def test_usage(self):
        for cmd in ([sys.executable, TOOL], ["bash", DRAW]):
            r = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn("使い方", r.stderr)


if __name__ == "__main__":
    unittest.main()
