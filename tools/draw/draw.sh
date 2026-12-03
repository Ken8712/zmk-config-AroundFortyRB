#!/usr/bin/env bash
# 前と後のキーマップの表（md）と図（png）を作る。
#   draw.sh <前の ref> <後の ref> <出力の頭>   → <頭>.md と <頭>.png
# 図は変わったキーのあるレイヤーだけ、前と後を縦に並べ、変わったキーに印（黄色）。
# 変わりが無ければ .md だけ（.png は作らない）。
# venv は ~/.local/share/af40-draw/venv（初回に requirements.txt から作る）。
set -euo pipefail
if [[ $# -ne 3 ]]; then
  echo "使い方: draw.sh <前の ref> <後の ref> <出力の頭>" >&2; exit 1
fi
before="$1" after="$2" out="$3"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
VENV="${AF40_DRAW_VENV:-$HOME/.local/share/af40-draw/venv}"
if ! "$VENV/bin/python" -c 'import cairosvg' 2>/dev/null; then
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q -r "$HERE/requirements.txt"
fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$ROOT" show "$before:config/AroundForty-RB.keymap" > "$tmp/before.keymap"
git -C "$ROOT" show "$after:config/AroundForty-RB.keymap" > "$tmp/after.keymap"
mkdir -p "$(dirname "$out")"
"$VENV/bin/python" "$HERE/keymap_diff.py" "$tmp/before.keymap" "$tmp/after.keymap" > "$out.md"
rm -f "$out.png"
if grep -q '^|---' "$out.md"; then
  "$VENV/bin/python" "$HERE/render.py" "$tmp/before.keymap" "$tmp/after.keymap" \
    "$ROOT/config/boards/shields/AroundForty-RB/AroundForty-RB.dtsi" "$tmp/k.svg"
  if [[ -f "$tmp/k.svg" ]]; then
    "$VENV/bin/python" -c 'import cairosvg,sys; cairosvg.svg2png(url=sys.argv[1], write_to=sys.argv[2], scale=1.5, background_color="white")' "$tmp/k.svg" "$out.png"
  fi
fi
echo "$out.md"; [[ -f "$out.png" ]] && echo "$out.png" || true
