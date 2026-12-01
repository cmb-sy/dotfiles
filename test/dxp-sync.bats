#!/usr/bin/env bats
# bin/dxp-sync: launchd's way into the vault's dxp-sync. A fake vault's sync.py records how it is called.

load "helpers/common"

setup() {
  make_tmpdir
  mkdir -p "$TEST_TMPDIR/vault/.claude/skills/dxp-sync" "$TEST_TMPDIR/home"
  cat > "$TEST_TMPDIR/vault/.claude/skills/dxp-sync/sync.py" <<'PY'
import os, sys
print("cwd=%s args=%s brew=%s" % (os.getcwd(), " ".join(sys.argv[1:]),
                                  "/opt/homebrew/bin" in os.environ["PATH"].split(":")))
PY
  export HOME="$TEST_TMPDIR/home" DXP_SYNC_VAULT="$TEST_TMPDIR/vault" DXP_SYNC_PYTHON="$(command -v python3)"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

@test "dxp-sync は保管庫で sync.py を --apply --quiet で動かし、出力を ~/.local/state/herdr/dxp-sync.log に足していく" {
  run "$REPO_DIR/bin/dxp-sync"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  log="$HOME/.local/state/herdr/dxp-sync.log"
  grep -qxF "cwd=$(cd "$TEST_TMPDIR/vault" && pwd -P) args=--apply --quiet brew=True" "$log"
  run "$REPO_DIR/bin/dxp-sync"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'args=--apply --quiet' "$log")" -eq 2 ]
}

@test "dxp-sync は保管庫が無ければ、その旨をログに残して 1 で終わる" {
  export DXP_SYNC_VAULT="$TEST_TMPDIR/missing"
  run "$REPO_DIR/bin/dxp-sync"
  [ "$status" -eq 1 ]
  grep -qF "no vault at $TEST_TMPDIR/missing" "$HOME/.local/state/herdr/dxp-sync.log"
}
