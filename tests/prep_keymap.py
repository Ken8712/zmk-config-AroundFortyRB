#!/usr/bin/env python3
"""試験用にキーマップを写す。native_sim（BLE なし・外のモジュールなし）で組めない参照だけを置き換える。

- `#include <behaviors/rgbled_widget.dtsi>` を外す（RGB のモジュールは試験に入れない）
- `&bt BT_SEL n` / `&bt BT_CLR` などを `&none` に（BLE なしでは &bt の実体が無い）
- `&af40_ota` と behavior 定義を `&none` / 削除に（ネイティブ試験に behavior を含めない）
使い方: prep_keymap.py <元の .keymap> <写し先>
"""
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
text = re.sub(r"^\s*#include\s*<behaviors/rgbled_widget\.dtsi>.*$", "", text, flags=re.M)
text = re.sub(r"&bt\s+BT_[A-Z_]+(\s+\d+)?", "&none", text)
text = re.sub(r"&af40_ota\b", "&none", text)
text = re.sub(r"(?m)^\s*af40_ota:\s*af40_ota\s*\{[^{}]*\};\s*", "", text)
open(dst, "w", encoding="utf-8").write(text)
