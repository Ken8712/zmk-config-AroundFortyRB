import pathlib
import unittest

import compare


class BluetoothSelectTest(unittest.TestCase):
    def test_select_bindings_and_macros(self):
        root = pathlib.Path(__file__).resolve().parents[2]
        text = compare.strip_comments((root / "config/AroundForty-RB.keymap").read_text())
        layers = dict(compare.children(compare.block(text, "keymap")))
        macros = dict(compare.children(compare.block(text, "macros")))
        for layer in ("bt", "Setting_Layer"):
            keys = compare.bindings(layers[layer])
            self.assertEqual(keys[6], "&bt_sel1")
            self.assertEqual(keys[9], "&bt_sel4")
        for index in (1, 4):
            macro = macros[f"bt_sel{index}"]
            self.assertEqual(compare.bindings(macro), ["&out OUT_BLE", f"&bt BT_SEL {index}"])


if __name__ == "__main__":
    unittest.main()
