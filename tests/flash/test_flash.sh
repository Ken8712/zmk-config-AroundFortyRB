#!/usr/bin/env bash
# tools/flash/flash.sh の試験。偽の gh・scp・ssh を PATH の頭に置いて、呼ばれ方を見る。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
FLASH="$HERE/../../tools/flash/flash.sh"
fail=0; pass=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
# gh run download <run> -R <repo> -D <dir>: FAKE_FILES（改行区切り）を <dir> の下に作る
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$FAKE_LOG"
if [ "$1 $2" = "run view" ]; then printf '%s\n' "${FAKE_RUN_VIEW:-.github/workflows/build.yml success main abc1234}"; exit 0; fi
dir=""; while [ $# -gt 0 ]; do [ "$1" = "-D" ] && dir="$2"; shift; done
printf '%s\n' "$FAKE_FILES" | while IFS= read -r f; do [ -n "$f" ] || continue; mkdir -p "$dir/$(dirname "$f")"; echo uf2 > "$dir/$f"; done
STUB
cat > "$T/bin/scp" <<'STUB'
#!/usr/bin/env bash
echo "scp $*" >> "$FAKE_LOG"
STUB
cat > "$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$FAKE_LOG"
last="${@: -1}"
if [ "$last" = exit ]; then exit "${FAKE_SSH_PROBE_RC:-0}"; fi
exit "${FAKE_SSH_RC:-0}"
STUB
cat > "$T/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$FAKE_LOG"
case "$*" in
  *"rev-parse --short=7 HEAD"*) echo "${FAKE_GIT_SHA:-9f8e7d6}" ;;
  *"rev-parse --abbrev-ref HEAD"*) echo "${FAKE_GIT_BRANCH:-main}" ;;
  *"status --porcelain"*) [ -n "${FAKE_GIT_DIRTY:-}" ] && echo " M tools/flash/flash.sh" ;;
esac
exit 0
STUB
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
GOOD='firmware/AroundForty-RB_R rgbled_adapter-xiao_ble__zmk-zmk.uf2
firmware/AroundForty-RB_L rgbled_adapter-xiao_ble__zmk-zmk.uf2
firmware/settings_reset-xiao_ble__zmk-zmk.uf2'

run() { bash "$FLASH" "$@" > "$T/out" 2>&1; echo $?; }
log() { export FAKE_LOG="$T/log.$1"; : > "$FAKE_LOG"; }
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1"; echo "--- log"; cat "$FAKE_LOG"; echo "--- out"; cat "$T/out"; fi; }

# downloads the run and picks one L and one R uf2
export FAKE_FILES="$GOOD"
log a; rc=$(run 12345 --yes)
check "downloads the run and picks one L and one R uf2" \
  '[ "$rc" = 0 ] && grep -q "^gh run download 12345 -R Ken8712/zmk-config-AroundFortyRB -D " "$FAKE_LOG" && grep -q "AroundForty-RB_L.*left.uf2" "$FAKE_LOG" && grep -q "AroundForty-RB_R.*right.uf2" "$FAKE_LOG" && grep -q -- "-LeftUf2 left.uf2 -RightUf2 right.uf2" "$FAKE_LOG"'

# refuses when two R uf2 match
export FAKE_FILES="$GOOD
other/AroundForty-RB_R rgbled_adapter-xiao_ble__zmk-zmk.uf2"
log b; rc=$(run 12345 --yes)
check "refuses when two R uf2 match" '[ "$rc" != 0 ] && ! grep -q "mkdir" "$FAKE_LOG" && ! grep -q "^scp" "$FAKE_LOG"'

# never passes settings_reset
export FAKE_FILES="$GOOD"
log c; rc=$(run 12345 --yes)
check "never passes settings_reset" '[ "$rc" = 0 ] && ! grep -q settings_reset "$FAKE_LOG"'

# without --yes only lists
log d; rc=$(run 12345)
check "without --yes only lists" '[ "$rc" = 0 ] && grep -q -- "-List" "$FAKE_LOG" && ! grep -q -- "-LeftUf2" "$FAKE_LOG"'
log e; rc=$(run 12345 --list)
check "--list only lists" '[ "$rc" = 0 ] && grep -q -- "-List" "$FAKE_LOG" && ! grep -q -- "-LeftUf2" "$FAKE_LOG"'

# passes the gpd tool's exit code through
export FAKE_SSH_RC=4
log f; rc=$(run 12345 --yes)
check "passes the exit code through" '[ "$rc" = 4 ]'
unset FAKE_SSH_RC

# uses AF40_GPD_HOST
export AF40_GPD_HOST=gpd-test
log g; rc=$(run 12345)
check "uses AF40_GPD_HOST" 'grep -q "^ssh .* gpd-test " "$FAKE_LOG" && ! grep -q " gpd-ts" "$FAKE_LOG"'
unset AF40_GPD_HOST

# refuses a run that is not a successful build
export FAKE_RUN_VIEW="test success main abc1234"
log i; rc=$(run 12345 --yes)
check "refuses a run that is not the build workflow" '[ "$rc" != 0 ] && ! grep -q "mkdir" "$FAKE_LOG" && ! grep -q "^gh run download" "$FAKE_LOG"'
export FAKE_RUN_VIEW=".github/workflows/build.yml failure main abc1234"
log j; rc=$(run 12345 --yes)
check "refuses a failed build" '[ "$rc" != 0 ] && ! grep -q "mkdir" "$FAKE_LOG" && ! grep -q "^scp" "$FAKE_LOG"'
unset FAKE_RUN_VIEW

# uses a per-run folder on gpd and does not hang on ssh
export FAKE_FILES="$GOOD"
log k; rc=$(run 12345 --yes)
check "uses a per-run folder on gpd" 'grep -q "af40-flash/12345/left.uf2" "$FAKE_LOG" && grep -q "af40-flash/12345/right.uf2" "$FAKE_LOG" && grep -q "BatchMode=yes" "$FAKE_LOG" && grep -q "ConnectTimeout=" "$FAKE_LOG"'

# refuses a non-numeric run id and extra arguments
log l; rc=$(run abc --yes)
check "refuses a non-numeric run id" '[ "$rc" != 0 ] && ! grep -q "^gh" "$FAKE_LOG"'
log m; rc=$(run 12345 --yes extra)
check "refuses extra arguments" '[ "$rc" != 0 ] && ! grep -q "^gh" "$FAKE_LOG"'

# missing run id
log h; rc=$(run )
check "refuses without a run id" '[ "$rc" != 0 ] && ! grep -q "^gh" "$FAKE_LOG"'

# gpd unreachable: stops before sending anything, exit 6
export FAKE_SSH_PROBE_RC=255
log n; rc=$(run 12345 --yes)
check "unreachable gpd stops before scp with exit 6" '[ "$rc" = 6 ] && ! grep -q "^scp" "$FAKE_LOG" && ! grep -q -- "-LeftUf2" "$FAKE_LOG" && ! grep -q "^gh run view" "$FAKE_LOG" && ! grep -q "^gh run download" "$FAKE_LOG" && grep -q "gpd に届かない" "$T/out"'
unset FAKE_SSH_PROBE_RC
log n2; rc=$(run 12345 --yes)
check "ssh and scp carry ServerAliveInterval" 'grep "^scp" "$FAKE_LOG" | grep -q "ServerAliveInterval=5" && grep "^ssh.*mkdir" "$FAKE_LOG" | grep -q "ServerAliveCountMax=3"'
check "main flash ssh has ServerAliveCountMax=12" 'grep "^ssh.*-LeftUf2" "$FAKE_LOG" | grep -q "ServerAliveCountMax=12"'

# prints the tool commit on the first line
log o; rc=$(run 12345)
check "prints tool commit first" '[ "$rc" = 0 ] && [ "$(head -1 "$T/out")" = "tool 9f8e7d6" ]'

# --yes refuses outside main / when dirty; the env lifts the branch check
export FAKE_GIT_BRANCH=feature
log p; rc=$(run 12345 --yes)
check "--yes refuses outside main" '[ "$rc" = 1 ] && ! grep -q "^ssh" "$FAKE_LOG" && ! grep -q "^scp" "$FAKE_LOG"'
log q; rc=$(run 12345)
check "--list is allowed outside main" '[ "$rc" = 0 ]'
export AF40_FLASH_ALLOW_BRANCH=1
log r; rc=$(run 12345 --yes)
check "--yes on a branch with AF40_FLASH_ALLOW_BRANCH=1 proceeds" '[ "$rc" = 0 ] && grep -q -- "-LeftUf2 left.uf2" "$FAKE_LOG"'
unset AF40_FLASH_ALLOW_BRANCH FAKE_GIT_BRANCH
export FAKE_GIT_DIRTY=1
log s; rc=$(run 12345 --yes)
check "--yes refuses a dirty working copy" '[ "$rc" = 1 ] && ! grep -q "^ssh" "$FAKE_LOG"'
unset FAKE_GIT_DIRTY

echo "flash.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
