#!/usr/bin/env bash
# AroundForty RB を gpd につないだまま書き込む（openclaw 側）。
#   flash.sh <run-id>          … 成果物を確かめ、gpd で左右の口を探すだけ（-List）
#   flash.sh <run-id> --list   … 同じ
#   flash.sh <run-id> --yes    … 右→左の順に書き込む（けんさんの OK の後だけ）
# 成果物は openclaw で取り、gpd には uf2 と ps1 だけを送る（gpd に GitHub の鍵を置かない）。
# settings_reset の uf2 は送らない（ペアリングが消える）。
# 終わりの値は gpd の af40-flash.ps1 のまま（0 済み／2 口／3 ドライブ／4 戻らない）。1 はこの道具の失敗。
set -euo pipefail

REPO="Ken8712/zmk-config-AroundFortyRB"
HOST="${AF40_GPD_HOST:-gpd-ts}"
REMOTE_DIR="AppData/Local/af40-flash"   # gpd の利用者のホームから（%LOCALAPPDATA%\af40-flash）
HERE="$(cd "$(dirname "$0")" && pwd)"

run_id="${1:-}"
mode="${2:---list}"
if [[ -z "$run_id" || "$run_id" == -* ]]; then
  echo "使い方: flash.sh <run-id> [--list|--yes]" >&2; exit 1
fi
case "$mode" in --list|--yes) ;; *) echo "知らない指定: $mode" >&2; exit 1 ;; esac

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
gh run download "$run_id" -R "$REPO" -D "$tmp"

pick() {  # pick <L|R> → ちょうど 1 つの uf2 のパス
  local found=()
  while IFS= read -r -d '' f; do found+=("$f"); done \
    < <(find "$tmp" -type f -name "*AroundForty-RB_$1*.uf2" -print0)
  if [[ ${#found[@]} -ne 1 ]]; then
    echo "AroundForty-RB_$1 の uf2 が ${#found[@]} 個（1 個のはず）: ${found[*]:-なし}" >&2; return 1
  fi
  printf '%s' "${found[0]}"
}
left="$(pick L)" || exit 1
right="$(pick R)" || exit 1
echo "run $run_id: 左 $(basename "$left") / 右 $(basename "$right")"

ssh "$HOST" "mkdir -p '$REMOTE_DIR'"
scp -q "$HERE/af40-flash.ps1" "$HOST:$REMOTE_DIR/af40-flash.ps1"
scp -q "$left" "$HOST:$REMOTE_DIR/left.uf2"
scp -q "$right" "$HOST:$REMOTE_DIR/right.uf2"

ps="cd '$REMOTE_DIR' && powershell.exe -NoProfile -ExecutionPolicy Bypass -File af40-flash.ps1"
set +e
if [[ "$mode" == --yes ]]; then
  ssh "$HOST" "$ps -LeftUf2 left.uf2 -RightUf2 right.uf2"
else
  ssh "$HOST" "$ps -List"
fi
rc=$?
set -e
exit "$rc"
