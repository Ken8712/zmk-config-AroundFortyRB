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
  [ -z "$pr" ] || [ -z "$commit" ] || usage   # --pr と --commit は 1 つだけ
  [[ -z "$pr" || "$pr" =~ ^[0-9]+$ ]] || usage
  [[ -z "$commit" || "$commit" =~ ^[0-9a-fA-F]{7,40}$ ]] || usage
  [ -z "$changes" ] || [ -r "$changes" ] || { echo "変わった所の md が読めない: $changes" >&2; exit 1; }
fi

nrfutil="${AF40_NRFUTIL:-$HOME/.local/share/af40-publish/venv/bin/adafruit-nrfutil}"
if [ ! -x "$nrfutil" ]; then nrfutil="$(command -v adafruit-nrfutil || true)"; fi

LATEST="$FW/latest"
keep=0; work=""; dl=""
cleanup() { [ -z "$dl" ] || rm -rf "$dl"; [ "$keep" = 1 ] || [ -z "$work" ] || rm -rf "$work"; }
trap cleanup EXIT
newwork() {  # 保管庫の中（同じファイルシステム）。点で始めて Obsidian に出さない。SIGKILL で残った 1 時間より古い物は消す
  mkdir -p "$FW"
  find "$FW" -maxdepth 1 -name '.publish-tmp.*' -mmin +60 -exec rm -rf {} + 2>/dev/null || true
  work="$(mktemp -d "$FW/.publish-tmp.XXXXXX")"; chmod 755 "$work"
}
# swap <新しいフォルダ> <rotate: 1 なら latest を previous に回す、0 なら latest を作り替えるだけ>
# 入れ替えの間は INT・TERM・HUP を無視し、keep=1（EXIT の掃除が $work を消さない）。失敗したら元に戻して keep=0。
# 戻せなかった時は $work を $FW/.publish-keep.* に改名して残す（自動では消さない）。
swap() {
  local new="$1" rotate="$2" old="$work/previous.old" moved_prev=0 moved_latest=0 bad=0
  trap '' INT TERM HUP; keep=1
  _swap_end() { trap - INT TERM HUP; keep=0; }
  _swap_stuck() {  # 戻せなかった: 残した場所を知らせる
    local kept="$FW/.publish-keep.$(date +%s).$$"
    if mv -T "$work" "$kept"; then work=""; echo "戻せなかった。残した物: $kept（previous.old・new など。手で確かめる）" >&2
    else echo "戻せなかった。残した物: $work" >&2; fi
    trap - INT TERM HUP; keep=1
  }
  if [ "$rotate" = 1 ]; then
    # previous を退避するのは latest がある時だけ（latest が無い所から始まる時は previous をそのまま残す）
    if [ -e "$LATEST" ] && [ -e "$FW/previous" ]; then
      mv -T "$FW/previous" "$old" || { echo "previous を退避できなかった（何も変えていない）" >&2; _swap_end; return 1; }
      moved_prev=1
    fi
    if [ -e "$LATEST" ]; then
      if ! mv -T "$LATEST" "$FW/previous"; then
        if [ "$moved_prev" = 1 ]; then mv -T "$old" "$FW/previous" || bad=1; fi
        echo "latest を previous に回せなかった" >&2
        if [ "$bad" = 1 ]; then _swap_stuck; else _swap_end; fi; return 1
      fi
      moved_latest=1
    fi
    if ! mv -T "$new" "$LATEST"; then
      if [ "$moved_latest" = 1 ]; then mv -T "$FW/previous" "$LATEST" || bad=1; fi
      if [ "$moved_prev" = 1 ] && [ "$bad" = 0 ]; then mv -T "$old" "$FW/previous" || bad=1; fi
      echo "latest に置けなかった（元に戻した）" >&2
      if [ "$bad" = 1 ]; then _swap_stuck; else _swap_end; fi; return 1
    fi
  else
    old="$work/latest.old"
    mv -T "$LATEST" "$old" || { echo "latest を退避できなかった（何も変えていない）" >&2; _swap_end; return 1; }
    if ! mv -T "$new" "$LATEST"; then
      mv -T "$old" "$LATEST" || bad=1
      echo "latest に置けなかった（元に戻した）" >&2
      if [ "$bad" = 1 ]; then _swap_stuck; else _swap_end; fi; return 1
    fi
  fi
  _swap_end
}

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
  newwork
  mkdir "$work/z" "$work/h"
  make_zips "$LATEST" "$work/z" "$work/h"
  cp -R "$LATEST" "$work/new"   # latest 全体の写しに zip と版.md を足して、1 度に入れ替える
  mv "$work/z/AroundForty-RB_L-ble.zip" "$work/z/AroundForty-RB_R-ble.zip" "$work/new/"
  python3 "$HERE/version_md.py" set-zip "$work/new/版.md" --sd-req "$sd_req"
  swap "$work/new" 0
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
dl="$(mktemp -d)"; newwork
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

# 4) 前に --zip-only で足した zip が控えにあれば引き継ぐ（同じ run の uf2 なので zip は今も合う）
old_store="$STORE/$run_id"
if [ -z "$sd_req" ] && [ -f "$old_store/AroundForty-RB_L-ble.zip" ] && [ -f "$old_store/AroundForty-RB_R-ble.zip" ] && [ -f "$old_store/版.md" ]; then
  cp "$old_store/AroundForty-RB_L-ble.zip" "$old_store/AroundForty-RB_R-ble.zip" "$new/"
  rc=0; python3 "$HERE/version_md.py" copy-zip-line "$old_store/版.md" "$new/版.md" || rc=$?
  [ "$rc" = 0 ] || [ "$rc" = 3 ] || { echo "版.md の zip の行を写せなかった（終わりの値 $rc）" >&2; exit 1; }
fi

# 5) store に控える → latest を previous に回して入れ替え（ここまでで失敗したら latest・previous はそのまま）
mkdir -p "$STORE"; rm -rf "$STORE/.$run_id.tmp"; cp -R "$new" "$STORE/.$run_id.tmp"
rm -rf "$STORE/$run_id"; mv -T "$STORE/.$run_id.tmp" "$STORE/$run_id"
swap "$new" 1
echo "置きました: $LATEST（run $run_id）。前の版は $FW/previous、控えは $STORE/$run_id"
