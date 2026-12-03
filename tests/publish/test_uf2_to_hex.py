"""tools/publish/uf2_to_hex.py の試験。 python3 -m unittest discover -s tests/publish"""
import os
import struct
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "tools", "publish"))
import uf2_to_hex  # noqa: E402

M0, M1, MEND = 0x0A324655, 0x9E5D5157, 0x0AB16F30
FAM = 0xADA52840


def block(addr, payload, family=FAM, flags=0x2000, n=0, total=1):
    data = payload + b"\x00" * (476 - len(payload))
    return struct.pack("<8I", M0, M1, flags, addr, len(payload), n, total, family) + data + struct.pack("<I", MEND)


def parse_hex(text):
    """Intel HEX → {番地: バイト}（04 型の上位番地を反映）、記録の型の並び"""
    mem, types, upper = {}, [], 0
    for line in text.splitlines():
        assert line.startswith(":"), line
        raw = bytes.fromhex(line[1:])
        assert sum(raw) & 0xFF == 0, "checksum " + line
        ln, off, typ = raw[0], (raw[1] << 8) | raw[2], raw[3]
        data = raw[4:4 + ln]
        types.append(typ)
        if typ == 4:
            upper = int.from_bytes(data, "big") << 16
        elif typ == 0:
            for i, b in enumerate(data):
                mem[upper + off + i] = b
    return mem, types


class Uf2ToHex(unittest.TestCase):
    def test_hex_keeps_uf2_target_addresses(self):
        # hex keeps uf2 target addresses
        uf2 = block(0x27000, bytes(range(16)), n=0, total=2) + block(0x27100, b"\xAA" * 4, n=1, total=2)
        text = uf2_to_hex.uf2_to_hex(uf2)
        mem, types = parse_hex(text)
        self.assertIn(4, types)  # 拡張リニア番地の行
        self.assertEqual(types[-1], 1)  # 終端
        self.assertEqual(min(mem), 0x27000)
        self.assertEqual(mem[0x27000], 0)
        self.assertEqual(mem[0x2700F], 15)
        self.assertEqual([mem[0x27100 + i] for i in range(4)], [0xAA] * 4)
        self.assertNotIn(0x27010, mem)
        self.assertEqual(len(mem), 20)

    def test_ignores_other_family_blocks(self):
        # ignores other family blocks
        uf2 = block(0x27000, b"\x11" * 8) + block(0x50000, b"\x22" * 8, family=0xDEADBEEF)
        mem, _ = parse_hex(uf2_to_hex.uf2_to_hex(uf2))
        self.assertEqual(set(mem), set(range(0x27000, 0x27008)))

    def test_family_flag_unset_blocks_are_kept_and_not_main_flash_dropped(self):
        # familyID の旗（0x2000）が無いブロックは全ファミリ向けなので残す。0x1（本体のフラッシュ外）は捨てる
        uf2 = block(0x27000, b"\x33" * 4, family=0, flags=0) + block(0x60000, b"\x44" * 4, flags=0x2001)
        mem, _ = parse_hex(uf2_to_hex.uf2_to_hex(uf2))
        self.assertEqual(set(mem), set(range(0x27000, 0x27004)))

    def test_crosses_64k_boundary_with_new_04_record(self):
        uf2 = block(0x2FFF0, bytes(range(32)))
        text = uf2_to_hex.uf2_to_hex(uf2)
        mem, types = parse_hex(text)
        self.assertEqual(types.count(4), 2)
        self.assertEqual(mem[0x2FFFF], 15)
        self.assertEqual(mem[0x30000], 16)

    def test_overlapping_blocks_are_an_error(self):
        uf2 = block(0x27000, b"\x11" * 8) + block(0x27004, b"\x22" * 8)
        with self.assertRaises(ValueError):
            uf2_to_hex.uf2_to_hex(uf2)

    def test_file_container_blocks_are_dropped(self):
        uf2 = block(0x27000, b"\x11" * 4) + block(0x60000, b"\x22" * 4, flags=0x3000)
        mem, _ = parse_hex(uf2_to_hex.uf2_to_hex(uf2))
        self.assertEqual(set(mem), set(range(0x27000, 0x27004)))

    def test_rejects_bad_magic(self):
        with self.assertRaises(ValueError):
            uf2_to_hex.uf2_to_hex(b"\x00" * 512)
        with self.assertRaises(ValueError):
            uf2_to_hex.uf2_to_hex(b"\x00" * 100)

    def test_hex_starts_at_0x27000(self):
        # 本物の latest の右の uf2（env AF40_REAL_UF2。読めなければ飛ばす）
        path = os.environ.get(
            "AF40_REAL_UF2", "/data/nc-ai/projects/キーボード/firmware/latest/AroundForty-RB_R.uf2")
        if not os.access(path, os.R_OK):
            self.skipTest("本物の uf2 が読めない: " + path)
        with open(path, "rb") as f:
            mem, _ = parse_hex(uf2_to_hex.uf2_to_hex(f.read()))
        self.assertEqual(min(mem), 0x27000)


if __name__ == "__main__":
    unittest.main()
