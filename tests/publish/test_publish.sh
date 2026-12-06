#!/usr/bin/env bash
# tools/publish/publish.sh の試験。偽の gh・adafruit-nrfutil、一時の保管庫と store（本物には触らない）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PUB="$HERE/../../tools/publish/publish.sh"
fail=0; pass=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

# 偽の uf2（0x27000 から 1 ブロック。中身は引数の 1 バイト）
mkuf2() {  # mkuf2 <出力> <バイト hex>
  python3 - "$1" "$2" <<'PY'
import struct, sys
data = bytes.fromhex(sys.argv[2]) * 16
blk = struct.pack("<8I", 0x0A324655, 0x9E5D5157, 0x2000, 0x27000, len(data), 0, 1, 0xADA52840)
blk += data + b"\0" * (476 - len(data)) + struct.pack("<I", 0x0AB16F30)
open(sys.argv[1], "wb").write(blk)
PY
}
mkdir -p "$T/art"
mkuf2 "$T/art/L.uf2" 11; mkuf2 "$T/art/R.uf2" 22; mkuf2 "$T/art/S.uf2" 33

# gh run view は FAKE_RUN_VIEW、gh run download は FAKE_GH_FAIL=1 なら途中まで作って失敗
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$FAKE_LOG"
if [ "$1 $2" = "run view" ]; then printf '%s\n' "${FAKE_RUN_VIEW:-.github/workflows/build.yml success main abc1234def}"; exit 0; fi
dir=""; while [ $# -gt 0 ]; do [ "$1" = "-D" ] && dir="$2"; shift; done
mkdir -p "$dir/firmware"
cp "$FAKE_ART/L.uf2" "$dir/firmware/AroundForty-RB_L rgbled_adapter-xiao_ble__zmk-zmk.uf2"
[ "${FAKE_GH_FAIL:-0}" = 1 ] && exit 1
cp "$FAKE_ART/R.uf2" "$dir/firmware/AroundForty-RB_R rgbled_adapter-xiao_ble__zmk-zmk.uf2"
cp "$FAKE_ART/S.uf2" "$dir/firmware/settings_reset-xiao_ble__zmk-zmk.uf2"
[ -n "${FAKE_EXTRA_R:-}" ] && cp "$FAKE_ART/R.uf2" "$dir/firmware/AroundForty-RB_R extra.uf2"
exit 0
STUB
# adafruit-nrfutil dfu genpkg … <zip>: 呼ばれ方を残し、最後の引数の zip を作る
cat > "$T/bin/adafruit-nrfutil" <<'STUB'
#!/usr/bin/env bash
echo "nrfutil $*" >> "$FAKE_LOG"
for a; do last="$a"; done
echo zip > "$last"
STUB
# 偽の mv: 最後の引数が FAKE_MV_FAIL_DEST（完全一致）で、その前が FAKE_MV_FAIL_SRC_SUFFIX（末尾一致）なら失敗する。ほかは本物
cat > "$T/bin/mv" <<'STUB'
#!/usr/bin/env bash
n=$#; dst="${!n}"; src="${@: -2:1}"
if [ -n "${FAKE_MV_FAIL_DEST:-}" ] && [ "$dst" = "$FAKE_MV_FAIL_DEST" ] && [[ "$src" == *"$FAKE_MV_FAIL_SRC_SUFFIX" ]]; then
  echo "mv $*（偽の失敗）" >> "$FAKE_LOG"; exit 1
fi
exec /bin/mv "$@"
STUB
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" FAKE_ART="$T/art" AF40_NRFUTIL="$T/bin/adafruit-nrfutil"

newenv() {  # newenv <名前> → 一時の保管庫と store
  export AF40_FIRMWARE_DIR="$T/$1/firmware" AF40_STORE_DIR="$T/$1/store" FAKE_LOG="$T/$1.log"
  mkdir -p "$AF40_FIRMWARE_DIR"; : > "$FAKE_LOG"; unset FAKE_GH_FAIL FAKE_EXTRA_R
}
run() { bash "$PUB" "$@" > "$T/out" 2>&1; echo $?; }
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1"; echo "--- log"; cat "$FAKE_LOG"; echo "--- out"; cat "$T/out"; fi; }

# 前の版（今の手書きの版.md に似せる。run: の行が無い）
seed() {
  mkdir -p "$AF40_FIRMWARE_DIR/latest"
  echo old-L > "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_L.uf2"
  echo old-R > "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2"
  printf '# 最新の版（手書き）\n' > "$AF40_FIRMWARE_DIR/latest/版.md"
}

# publish rotates latest to previous
newenv a; seed; rc=$(run 111 --pr 7)
check "publish rotates latest to previous" \
  '[ "$rc" = 0 ] && [ "$(cat "$AF40_FIRMWARE_DIR/previous/AroundForty-RB_R.uf2")" = old-R ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_L.uf2" ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2" ] && [ -f "$AF40_FIRMWARE_DIR/latest/settings_reset.uf2" ] && [ "$(head -1 "$AF40_FIRMWARE_DIR/latest/版.md")" = "run: 111" ] && ! cmp -s "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2" "$AF40_FIRMWARE_DIR/previous/AroundForty-RB_R.uf2" && ls "$AF40_FIRMWARE_DIR" | grep -qx previous && [ "$(ls -A "$AF40_FIRMWARE_DIR" | wc -l)" = 2 ]'
grep -q "PR #7" "$AF40_FIRMWARE_DIR/latest/版.md" && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: 版.md に PR #7"; }

# first publish with no latest at all
newenv a2; rc=$(run 111 --commit deadbeef)
check "first publish without previous latest" '[ "$rc" = 0 ] && [ -f "$AF40_FIRMWARE_DIR/latest/版.md" ] && [ ! -e "$AF40_FIRMWARE_DIR/previous" ] && grep -q deadbeef "$AF40_FIRMWARE_DIR/latest/版.md"'

# failed download leaves latest and previous untouched
newenv b; seed; mkdir -p "$AF40_FIRMWARE_DIR/previous"; echo prev > "$AF40_FIRMWARE_DIR/previous/x.uf2"
export FAKE_GH_FAIL=1; rc=$(run 222 --pr 8); unset FAKE_GH_FAIL
check "failed download leaves latest and previous untouched" \
  '[ "$rc" != 0 ] && [ "$(cat "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2")" = old-R ] && [ "$(cat "$AF40_FIRMWARE_DIR/previous/x.uf2")" = prev ] && [ "$(ls -A "$AF40_FIRMWARE_DIR" | wc -l)" = 2 ] && [ ! -e "$AF40_STORE_DIR/222" ]'

# refuses a run that is not a successful build; refuses two R uf2
newenv c; seed; export FAKE_RUN_VIEW=".github/workflows/test.yml success main abc"; rc=$(run 333 --pr 9); unset FAKE_RUN_VIEW
check "refuses a run of another workflow" '[ "$rc" != 0 ] && [ "$(cat "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2")" = old-R ] && ! grep -q "run download" "$FAKE_LOG"'
newenv c2; seed; export FAKE_EXTRA_R=1; rc=$(run 333 --pr 9); unset FAKE_EXTRA_R
check "refuses when two R uf2 match" '[ "$rc" != 0 ] && [ "$(cat "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2")" = old-R ]'

# same run twice is a no-op
newenv d; seed; run 444 --pr 10 > /dev/null; before="$(cd "$AF40_FIRMWARE_DIR" && find . -type f | sort | xargs sha1sum | sha1sum)"
: > "$FAKE_LOG"; rc=$(run 444 --pr 10); after="$(cd "$AF40_FIRMWARE_DIR" && find . -type f | sort | xargs sha1sum | sha1sum)"
check "same run twice is a no-op" '[ "$rc" = 0 ] && [ "$before" = "$after" ] && grep -q "もう置いてあります" "$T/out" && ! grep -q "run download" "$FAKE_LOG"'

# zip-only adds two zips with given sd-req
newenv e; seed; run 555 --pr 11 > /dev/null; : > "$FAKE_LOG"; rc=$(run 555 --zip-only --sd-req 0x0123)
check "zip-only adds two zips with given sd-req" \
  '[ "$rc" = 0 ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_L-ble.zip" ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R-ble.zip" ] && [ "$(grep -c "^nrfutil dfu genpkg" "$FAKE_LOG")" = 2 ] && grep -q -- "--dev-type 0x0052 --sd-req 0x0123 --application " "$FAKE_LOG" && ! grep -q -- "--dev-revision" "$FAKE_LOG" && [ -f "$AF40_STORE_DIR/555/AroundForty-RB_R-ble.zip" ]'
check "zip-only keeps previous and the uf2s" '[ "$(cat "$AF40_FIRMWARE_DIR/previous/AroundForty-RB_R.uf2")" = old-R ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R.uf2" ] && grep -q "0x0123" "$AF40_FIRMWARE_DIR/latest/版.md"'

# the hex passed to genpkg starts at 0x27000 (入力は偽の uf2)
check "genpkg gets a hex made from the uf2" 'grep -q "nrfutil dfu genpkg .* --application .*\.hex " "$FAKE_LOG"'

# never zips settings_reset
check "never zips settings_reset" '! grep -qi settings_reset "$FAKE_LOG" && [ -z "$(ls "$AF40_FIRMWARE_DIR/latest" | grep -i "settings.*zip")" ]'

# zip-only for a run that is not in latest is refused
newenv f; seed; rc=$(run 666 --zip-only --sd-req 0x0123)
check "zip-only refuses when latest is another run" '[ "$rc" != 0 ] && ! grep -q "^nrfutil" "$FAKE_LOG"'

# copies the run to the store
newenv g; seed; rc=$(run 777 --pr 12)
check "copies the run to the store" \
  '[ "$rc" = 0 ] && [ -f "$AF40_STORE_DIR/777/AroundForty-RB_L.uf2" ] && [ -f "$AF40_STORE_DIR/777/AroundForty-RB_R.uf2" ] && [ -f "$AF40_STORE_DIR/777/settings_reset.uf2" ] && [ -f "$AF40_STORE_DIR/777/版.md" ]'

# version md has three ways and recovery
md="$AF40_FIRMWARE_DIR/latest/版.md"
check "version md has three ways and recovery" \
  'grep -q "gpd" "$md" && grep -q "iPad の USB" "$md" && grep -q "iPad の Bluetooth" "$md" && grep -q "リセットを 1 回押す" "$md" && grep -q "2 回押し" "$md" && grep -q "2 台目（左）は試さない" "$md" && grep -q "前の版も消えている" "$md" && grep -q "Packet Receipt Notifications" "$md" && grep -q "previous" "$md" && grep -q "settings_reset.uf2" "$md" && grep -q "FnL2" "$md" && grep -q "キーマップの変わりなし" "$md"'

# --changes: 渡した md がそのまま入る
newenv h; seed; printf '## 変わった所\n- テストの変更 XYZ\n' > "$T/ch.md"; rc=$(run 888 --pr 13 --changes "$T/ch.md")
check "changes file is embedded as is" '[ "$rc" = 0 ] && grep -q "テストの変更 XYZ" "$AF40_FIRMWARE_DIR/latest/版.md" && ! grep -q "キーマップの変わりなし" "$AF40_FIRMWARE_DIR/latest/版.md"'

# 入れ替えの途中の失敗は元に戻す（偽の mv）
snap() { (cd "$AF40_FIRMWARE_DIR" && find . -type f -not -path './.publish-tmp.*' | sort | xargs sha1sum | sha1sum); }
newenv j; seed; mkdir -p "$AF40_FIRMWARE_DIR/previous"; echo prev > "$AF40_FIRMWARE_DIR/previous/x.uf2"; before="$(snap)"
export FAKE_MV_FAIL_DEST="$AF40_FIRMWARE_DIR/previous" FAKE_MV_FAIL_SRC_SUFFIX="/latest"; rc=$(run 1001 --pr 20); unset FAKE_MV_FAIL_DEST FAKE_MV_FAIL_SRC_SUFFIX
check "rotation failure (latest to previous) restores previous" '[ "$rc" != 0 ] && [ "$(snap)" = "$before" ] && [ ! -e "$AF40_FIRMWARE_DIR/previous/latest" ]'
newenv k; seed; mkdir -p "$AF40_FIRMWARE_DIR/previous"; echo prev > "$AF40_FIRMWARE_DIR/previous/x.uf2"; before="$(snap)"
export FAKE_MV_FAIL_DEST="$AF40_FIRMWARE_DIR/latest" FAKE_MV_FAIL_SRC_SUFFIX="/new"; rc=$(run 1002 --pr 21); unset FAKE_MV_FAIL_DEST FAKE_MV_FAIL_SRC_SUFFIX
check "failure placing the new latest restores latest and previous" '[ "$rc" != 0 ] && [ "$(snap)" = "$before" ] && [ "$(cat "$AF40_FIRMWARE_DIR/previous/x.uf2")" = prev ]'
newenv l; seed; before="$(snap)"
export FAKE_MV_FAIL_DEST="$AF40_FIRMWARE_DIR/latest" FAKE_MV_FAIL_SRC_SUFFIX="/new"; rc=$(run 1003 --pr 22); unset FAKE_MV_FAIL_DEST FAKE_MV_FAIL_SRC_SUFFIX
check "failure with no previous restores latest and leaves no previous" '[ "$rc" != 0 ] && [ "$(snap)" = "$before" ] && [ ! -e "$AF40_FIRMWARE_DIR/previous" ]'
newenv m; seed; run 1004 --pr 23 > /dev/null; before="$(snap)"
export FAKE_MV_FAIL_DEST="$AF40_FIRMWARE_DIR/latest" FAKE_MV_FAIL_SRC_SUFFIX="/new"; rc=$(run 1004 --zip-only --sd-req 0x0123); unset FAKE_MV_FAIL_DEST FAKE_MV_FAIL_SRC_SUFFIX
check "zip-only swap failure leaves latest as it was" '[ "$rc" != 0 ] && [ "$(snap)" = "$before" ] && [ ! -e "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_R-ble.zip" ]'
# 1 時間より古い一時のフォルダは次の実行で消える。新しいのは消さない
newenv n; seed; mkdir "$AF40_FIRMWARE_DIR/.publish-tmp.OLD" "$AF40_FIRMWARE_DIR/.publish-tmp.NEW"; touch -d '2 hours ago' "$AF40_FIRMWARE_DIR/.publish-tmp.OLD"
rc=$(run 1005 --pr 24)
check "stale tmp dirs are removed" '[ "$rc" = 0 ] && [ ! -e "$AF40_FIRMWARE_DIR/.publish-tmp.OLD" ] && [ -e "$AF40_FIRMWARE_DIR/.publish-tmp.NEW" ] && [ "$(ls -A "$AF40_FIRMWARE_DIR" | grep -vc "^\.publish-tmp\.NEW$")" = 2 ]'
# 控えの zip は同じ run を置き直しても残る
newenv o; seed; run 1006 --pr 25 > /dev/null; run 1006 --zip-only --sd-req 0x0123 > /dev/null; run 1007 --pr 26 > /dev/null
rc=$(run 1006 --pr 25)
check "republishing an archived run keeps its zips" '[ "$rc" = 0 ] && [ -f "$AF40_STORE_DIR/1006/AroundForty-RB_R-ble.zip" ] && [ -f "$AF40_FIRMWARE_DIR/latest/AroundForty-RB_L-ble.zip" ] && grep -q "sd-req 0x0123" "$AF40_FIRMWARE_DIR/latest/版.md" && grep -q "sd-req 0x0123" "$AF40_STORE_DIR/1006/版.md"'
check "version md names the vault previous folder" 'grep -q "firmware/previous/" "$AF40_FIRMWARE_DIR/latest/版.md" && ! grep -q "\.\./previous" "$AF40_FIRMWARE_DIR/latest/版.md"'

# latest が無く previous に旧 latest がある所（2 つ目の rename の後の停止）から始めても、次の実行で直る
newenv p; mkdir -p "$AF40_FIRMWARE_DIR/previous"; echo oldlatest > "$AF40_FIRMWARE_DIR/previous/AroundForty-RB_R.uf2"
rc=$(run 1010 --pr 30)
check "no latest and previous=old latest self-heals" '[ "$rc" = 0 ] && [ "$(cat "$AF40_FIRMWARE_DIR/previous/AroundForty-RB_R.uf2")" = oldlatest ] && [ "$(head -1 "$AF40_FIRMWARE_DIR/latest/版.md")" = "run: 1010" ] && [ ! -e "$AF40_FIRMWARE_DIR/previous/latest" ]'

# 戻せない失敗: 残した物が .publish-keep.* にあり、古くなっても次の実行で消えない
newenv q; seed; mkdir -p "$AF40_FIRMWARE_DIR/previous"; echo prev > "$AF40_FIRMWARE_DIR/previous/x.uf2"
export FAKE_MV_FAIL_DEST="$AF40_FIRMWARE_DIR/latest" FAKE_MV_FAIL_SRC_SUFFIX=""; rc=$(run 1011 --pr 31); unset FAKE_MV_FAIL_DEST FAKE_MV_FAIL_SRC_SUFFIX
keepdir="$(ls -d "$AF40_FIRMWARE_DIR"/.publish-keep.* 2>/dev/null | head -1)"
check "unrecoverable rollback keeps the work dir as .publish-keep" '[ "$rc" != 0 ] && [ -n "$keepdir" ] && [ "$(cat "$keepdir/previous.old/x.uf2")" = prev ] && grep -q ".publish-keep" "$T/out"'
touch -d '3 hours ago' "$keepdir"; export FAKE_MV_FAIL_DEST=""; rc=$(run 1012 --pr 32)
check "stale cleanup does not touch .publish-keep" '[ -d "$keepdir/previous.old" ]'

# 引数の誤り
newenv i; rc=$(run); check "no args prints usage" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'
rc=$(run 999); check "missing source prints usage" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'
rc=$(run abc --pr 1); check "non numeric run prints usage" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'
rc=$(run 999 --pr 1 --commit abcdef1); check "pr and commit together prints usage" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'
rc=$(run 999 --zip-only); check "zip-only needs sd-req" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'
rc=$(run 999 --zip-only --sd-req zzz); check "bad sd-req is refused" '[ "$rc" = 1 ] && grep -q "^使い方:" "$T/out"'

echo "PASS: $pass / FAIL: $fail"
[ "$fail" = 0 ]
