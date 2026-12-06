#!/usr/bin/env bash
# AroundForty RB を gpd につないだまま書き込む（openclaw 側）。
#   flash.sh <run-id>          … 成果物を確かめ、gpd で左右の口を探すだけ（-List）
#   flash.sh <run-id> --list   … 同じ
#   flash.sh <run-id> --yes    … 右→左の順に書き込む（けんさんの OK の後だけ）
# 成果物は openclaw で取り、gpd には uf2 と ps1 だけを送る（gpd に GitHub の鍵を置かない）。
# settings_reset の uf2 は送らない（ペアリングが消える）。
# 終わりの値は gpd の af40-flash.ps1 のまま（0 済み／2・3 何も書いていない／4 書いた側が戻らない／
# 5 BOOT の後で止まった。4・5 は出力の STATUS の行で左右の状態を見る。7 gpd 側がロック中＝何もしていない）。
# 1 はこの道具の失敗（何も書いていない）。6 は gpd に届かない（何も送っていない）。
# 出力の 1 行目は `tool <commit 7 字>`。--yes は作業コピーが main でない・汚れていれば値 1 で止まる
# （env AF40_FLASH_ALLOW_BRANCH=1 で枝の確かめだけ外せる＝試しの版の書き込み用）。
# 255 は ssh の失敗か途中で切れた＝状態が分からない。`flash.sh <run-id> --list` で確かめる。
set -euo pipefail

REPO="Ken8712/zmk-config-AroundFortyRB"
HOST="${AF40_GPD_HOST:-gpd-ts}"
BODY_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=12)  # 書き込みの本体（5 秒 × 12 = 60 秒）
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3)
HERE="$(cd "$(dirname "$0")" && pwd)"

run_id="${1:-}"
mode="${2:---list}"
if [[ ! "$run_id" =~ ^[0-9]+$ || $# -gt 2 ]]; then
  echo "使い方: flash.sh <run-id（数字）> [--list|--yes]" >&2; exit 1
fi
REMOTE_DIR="AppData/Local/af40-flash/$run_id"   # gpd の利用者のホームから（%LOCALAPPDATA%\af40-flash\<run-id>）
case "$mode" in --list|--yes) ;; *) echo "知らない指定: $mode" >&2; exit 1 ;; esac

echo "tool $(git -C "$HERE" rev-parse --short=7 HEAD 2>/dev/null || echo unknown)"
if [[ "$mode" == --yes ]]; then
  cur_branch="$(git -C "$HERE" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
  if [[ "$cur_branch" != main && "${AF40_FLASH_ALLOW_BRANCH:-}" != 1 ]]; then
    echo "作業コピーが main ではない（$cur_branch）。止めます（試しの版なら AF40_FLASH_ALLOW_BRANCH=1）" >&2; exit 1
  fi
  if [[ -n "$(git -C "$HERE" status --porcelain -uno 2>/dev/null)" ]]; then
    echo "作業コピーに未コミットの変更がある。止めます" >&2; exit 1
  fi
fi

if ! ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 "$HOST" exit; then
  echo "gpd に届かない（眠っている・ネットに居ない見込み）。gpd の電源ボタンで起こしてから、もう一度" >&2; exit 6
fi  # 最初に: 届かなければ何も取らない・送らない

# どの run か: build の workflow で成功した物だけ
read -r wf concl branch sha < <(gh run view "$run_id" -R "$REPO" \
  --json workflowName,conclusion,headBranch,headSha -q '"\(.workflowName) \(.conclusion) \(.headBranch) \(.headSha)"')
echo "run $run_id: $wf / $concl / 枝 $branch / ${sha:0:7}"
if [[ "$wf" != ".github/workflows/build.yml" || "$concl" != success ]]; then
  echo "build の workflow で成功した run ではない（$wf / $concl）。止めます" >&2; exit 1
fi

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
echo "uf2: 左 $(basename "$left") / 右 $(basename "$right")"

ssh "${SSH_OPTS[@]}" "$HOST" "mkdir -p '$REMOTE_DIR'"
scp -q "${SSH_OPTS[@]}" "$HERE/af40-flash.ps1" "$HOST:$REMOTE_DIR/af40-flash.ps1"
scp -q "${SSH_OPTS[@]}" "$left" "$HOST:$REMOTE_DIR/left.uf2"
scp -q "${SSH_OPTS[@]}" "$right" "$HOST:$REMOTE_DIR/right.uf2"

ps="cd '$REMOTE_DIR' && powershell.exe -NoProfile -ExecutionPolicy Bypass -File af40-flash.ps1"
set +e
if [[ "$mode" == --yes ]]; then
  ssh "${BODY_OPTS[@]}" "$HOST" "$ps -LeftUf2 left.uf2 -RightUf2 right.uf2"
else
  ssh "${BODY_OPTS[@]}" "$HOST" "$ps -List"
fi
rc=$?
set -e
exit "$rc"
