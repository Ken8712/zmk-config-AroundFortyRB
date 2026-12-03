#!/usr/bin/env python3
"""uf2 を Intel HEX に直す（Bluetooth の書き込みの zip の元にする）。

  uf2_to_hex.py <in.uf2> <out.hex>

- 各ブロックの targetAddr・payloadSize のとおりに置く（番地順）。
- familyID の旗（0x2000）があり、id が 0xADA52840（nRF52840）でないブロックは捨てる。
  旗が無いブロックは UF2 の決まりで全ファミリ向けなので残す。
- 旗 0x1（本体のフラッシュに書かない）・0x1000（ファイルの入れ物）のブロックは捨てる。
- 番地が重なるブロックは ValueError。
"""
import struct
import sys

MAGIC0, MAGIC1, MAGIC_END = 0x0A324655, 0x9E5D5157, 0x0AB16F30
FAMILY_NRF52840 = 0xADA52840
FLAG_NOT_MAIN_FLASH = 0x00000001
FLAG_FILE_CONTAINER = 0x00001000
FLAG_FAMILY_ID = 0x00002000
REC = 16  # 1 行のバイト数


def _record(typ, addr16, data=b""):
    body = bytes([len(data), (addr16 >> 8) & 0xFF, addr16 & 0xFF, typ]) + data
    return ":" + (body + bytes([(-sum(body)) & 0xFF])).hex().upper()


def uf2_to_hex(uf2_bytes):
    if len(uf2_bytes) == 0 or len(uf2_bytes) % 512:
        raise ValueError("uf2 の長さが 512 の倍数でない")
    mem = {}
    for off in range(0, len(uf2_bytes), 512):
        blk = uf2_bytes[off:off + 512]
        m0, m1, flags, addr, size, _no, _total, fam = struct.unpack("<8I", blk[:32])
        (mend,) = struct.unpack("<I", blk[508:512])
        if (m0, m1, mend) != (MAGIC0, MAGIC1, MAGIC_END):
            raise ValueError("uf2 のブロック %d の magic が違う" % (off // 512))
        if size > 476:
            raise ValueError("uf2 のブロック %d の payloadSize が大きすぎる" % (off // 512))
        if flags & (FLAG_NOT_MAIN_FLASH | FLAG_FILE_CONTAINER):
            continue
        if flags & FLAG_FAMILY_ID and fam != FAMILY_NRF52840:
            continue
        for i, b in enumerate(blk[32:32 + size]):
            if addr + i in mem:
                raise ValueError("uf2 のブロックが重なっている（番地 0x%X）" % (addr + i))
            mem[addr + i] = b
    if not mem:
        raise ValueError("nRF52840 向けのブロックが無い")
    lines, upper, addrs = [], None, sorted(mem)
    i = 0
    while i < len(addrs):
        a = addrs[i]
        j = i
        while j + 1 < len(addrs) and addrs[j + 1] == addrs[j] + 1 and (addrs[j + 1] >> 16) == (a >> 16) \
                and j + 1 - i < REC and (addrs[j + 1] & ~(REC - 1)) == (a & ~(REC - 1)):
            j += 1
        if (a >> 16) != upper:
            upper = a >> 16
            lines.append(_record(4, 0, struct.pack(">H", upper)))
        lines.append(_record(0, a & 0xFFFF, bytes(mem[x] for x in addrs[i:j + 1])))
        i = j + 1
    lines.append(_record(1, 0))
    return "\n".join(lines) + "\n"


def main(argv):
    if len(argv) != 3:
        print("使い方: uf2_to_hex.py <in.uf2> <out.hex>", file=sys.stderr)
        return 1
    with open(argv[1], "rb") as f:
        text = uf2_to_hex(f.read())
    with open(argv[2], "w") as f:
        f.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
