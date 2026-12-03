#!/usr/bin/env bash
# 合格した版を保管庫の firmware/latest に置く（openclaw 側）。
#   publish.sh <run> (--pr <n>|--commit <sha>) [--changes <md>] [--sd-req <0x…>]
#   publish.sh <run> --zip-only --sd-req <0x…>     … latest にある run に Bluetooth 用の zip を足す
# env: AF40_FIRMWARE_DIR（既定 /data/nc-ai/projects/キーボード/firmware）、AF40_STORE_DIR（既定 /data/store/keyboard/firmware）、
#      AF40_NRFUTIL（既定 ~/.local/share/af40-publish/venv/bin/adafruit-nrfutil。無ければ PATH の adafruit-nrfutil）
# latest は前の版を previous に回してから置く。一時のフォルダ（同じファイルシステム）に揃えてから mv で入れ替える。
# settings_reset の zip は作らない（ペアリングが消える）。
set -euo pipefail

REPO="Ken8712/zmk-config-AroundFortyRB"
FW="${AF40_FIRMWARE_DIR:-/data/nc-ai/projects/キーボード/firmware}"
STORE="${AF40_STORE_DIR:-/data/store/keyboard/firmware}"
HERE="$(cd "$(dirname "$0")" && pwd)"
usage() { echo "使い方: publish.sh <run> (--pr <n>|--commit <sha>) [--changes <md>] [--sd-req <0x…>] | publish.sh <run> --zip-only --sd-req <0x…>" >&2; exit 1; }

run_id="${1:-}"; [[ "$run_id" =~ ^[0-9]+$ ]] || usage; shift
pr="" commit="" changes="" sd_req="" zip_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --pr) [ $# -ge 2 ] || usage; pr="$2"; shift 2 ;;
    --commit) [ $# -ge 2 ] || usage; commit="$2"; shift 2 ;;
    --changes) [ $# -ge 2 ] || usage; changes="$2"; shift 2 ;;
    --sd-req) [ $# -ge 2 ] || usage; sd_req="$2"; shift 2 ;;
    --zip-only) zip_only=1; shift ;;
    *) usage ;;
  esac
done
[[ -z "$sd_req" || "$sd_req" =~ ^0[xX][0-9A-Fa-f]+(,0[xX][0-9A-Fa-f]+)*$ ]] || usage
if [ "$zip_only" = 1 ]; then [ -n "$sd_req" ] || usage
else
  [ -n "$pr$commit" ] || usage
  [[ -z "$pr" || "$pr" =~ ^[0-9]+$ ]] || usage
  [[ -z "$commit" || "$commit" =~ ^[0-9a-fA-F]{7,40}$ ]] || usage
  [ -z "$changes" ] || [ -r "$changes" ] || { echo "変わった所の md が読めない: $changes" >&2; exit 1; }
fi

nrfutil="${AF40_NRFUTIL:-$HOME/.local/share/af40-publish/venv/bin/adafruit-nrfutil}"
if [ ! -x "$nrfutil" ]; then nrfutil="$(command -v adafruit-nrfutil || true)"; fi

LATEST="$FW/latest"
latest_run() { sed -n '1s/^run: *//p' "$LATEST/版.md" 2>/dev/null || true; }   # run: の行が無い手書きの版は空＝別の run

make_zips() {  # make_zips <uf2 のあるフォルダ> <zip を作るフォルダ> <作業用フォルダ>
  [ -n "$nrfutil" ] && [ -x "$nrfutil" ] || { echo "adafruit-nrfutil が無い（tools/publish/requirements.txt を ~/.local/share/af40-publish/venv に入れる）" >&2; return 1; }
  local side
  for side in L R; do
    python3 "$HERE/uf2_to_hex.py" "$1/AroundForty-RB_$side.uf2" "$3/AroundForty-RB_$side.hex"
    "$nrfutil" dfu genpkg --dev-type 0x0052 --sd-req "$sd_req" --application "$3/AroundForty-RB_$side.hex" "$2/AroundForty-RB_$side-ble.zip" > /dev/null
  done
}

if [ "$zip_only" = 1 ]; then
  [ -f "$LATEST/版.md" ] && [ "$(latest_run)" = "$run_id" ] || { echo "latest は run $run_id ではない（${LATEST}。先に publish.sh $run_id --pr … で置く）" >&2; exit 1; }
  for f in AroundForty-RB_L.uf2 AroundForty-RB_R.uf2; do [ -f "$LATEST/$f" ] || { echo "latest に $f が無い" >&2; exit 1; }; done
  work="$(mktemp -d "$FW/.publish-tmp.XXXXXX")"; trap 'rm -rf "$work"' EXIT
  mkdir "$work/z" "$work/h"
  make_zips "$LATEST" "$work/z" "$work/h"
  cp "$LATEST/版.md" "$work/版.md"; python3 "$HERE/version_md.py" set-zip "$work/版.md" --sd-req "$sd_req"
  mv -f "$work/z/AroundForty-RB_L-ble.zip" "$work/z/AroundForty-RB_R-ble.zip" "$LATEST/"
  mv -f "$work/版.md" "$LATEST/版.md"
  if [ -d "$STORE/$run_id" ]; then cp -f "$LATEST/AroundForty-RB_L-ble.zip" "$LATEST/AroundForty-RB_R-ble.zip" "$LATEST/版.md" "$STORE/$run_id/"; fi
  echo "zip を足しました（sd-req $sd_req）: $LATEST"
  exit 0
fi

# 1) 1 つ目: build の workflow で成功した run だけ（flash.sh と同じ確かめ）
read -r wf concl branch sha < <(gh run view "$run_id" -R "$REPO" \
  --json workflowName,conclusion,headBranch,headSha -q '"\(.workflowName) \(.conclusion) \(.headBranch) \(.headSha)"')
echo "run $run_id: $wf / $concl / 枝 $branch / ${sha:0:7}"
if [[ "$wf" != ".github/workflows/build.yml" || "$concl" != success ]]; then
  echo "build の workflow で成功した run ではない（$wf / $concl）。止めます" >&2; exit 1
fi
if [ "$(latest_run)" = "$run_id" ]; then echo "もう置いてあります（run $run_id、$LATEST）。何もしません"; exit 0; fi

# 2) 成果物（左・右・設定のリセットが 1 つずつ）
mkdir -p "$FW"
dl="$(mktemp -d)"; work="$(mktemp -d "$FW/.publish-tmp.XXXXXX")"
trap 'rm -rf "$dl" "$work"' EXIT
gh run download "$run_id" -R "$REPO" -D "$dl"
pick() {  # pick <パターン> → ちょうど 1 つの uf2
  local found=() f
  while IFS= read -r -d '' f; do found+=("$f"); done < <(find "$dl" -type f -name "$1" -print0)
  if [[ ${#found[@]} -ne 1 ]]; then echo "$1 の uf2 が ${#found[@]} 個（1 個のはず）" >&2; return 1; fi
  printf '%s' "${found[0]}"
}
left="$(pick '*AroundForty-RB_L*.uf2')"; right="$(pick '*AroundForty-RB_R*.uf2')"; reset="$(pick 'settings_reset*.uf2')"

# 3) 一時のフォルダに latest の形を揃える
new="$work/new"; mkdir "$new"
cp "$left" "$new/AroundForty-RB_L.uf2"; cp "$right" "$new/AroundForty-RB_R.uf2"; cp "$reset" "$new/settings_reset.uf2"
args=(render --run "$run_id" --branch "$branch" --head-sha "$sha" --date "$(date '+%Y-%m-%d %H:%M')")
[ -n "$pr" ] && args+=(--pr "$pr"); [ -n "$commit" ] && args+=(--commit "$commit"); [ -n "$changes" ] && args+=(--changes "$changes")
python3 "$HERE/version_md.py" "${args[@]}" > "$new/版.md"
if [ -n "$sd_req" ]; then
  mkdir "$work/h"; make_zips "$new" "$new" "$work/h"; python3 "$HERE/version_md.py" set-zip "$new/版.md" --sd-req "$sd_req"
fi

# 4) store に控える → latest を previous に回して入れ替え（ここまでで失敗したら latest・previous はそのまま）
mkdir -p "$STORE"; rm -rf "$STORE/.$run_id.tmp"; cp -R "$new" "$STORE/.$run_id.tmp"
rm -rf "$STORE/$run_id"; mv "$STORE/.$run_id.tmp" "$STORE/$run_id"
if [ -e "$LATEST" ]; then
  mv "$FW/previous" "$work/previous.old" 2>/dev/null || true
  if ! mv "$LATEST" "$FW/previous"; then mv "$work/previous.old" "$FW/previous" 2>/dev/null || true; echo "latest を previous に回せなかった" >&2; exit 1; fi
fi
if ! mv "$new" "$LATEST"; then
  mv "$FW/previous" "$LATEST" 2>/dev/null || true; mv "$work/previous.old" "$FW/previous" 2>/dev/null || true
  echo "latest に置けなかった（元に戻した）" >&2; exit 1
fi
echo "置きました: $LATEST（run $run_id）。前の版は $FW/previous、控えは $STORE/$run_id"
