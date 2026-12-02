#!/usr/bin/env bats
# 新しいセッションのタブを、同じリポジトリで作業しているタブのあるワークスペースに作る。

load "helpers/common"
bats_require_minimum_version 1.5.0

setup() {
  make_tmpdir
  for r in app other; do
    git init -q "$TEST_TMPDIR/$r"
    git -C "$TEST_TMPDIR/$r" remote add origin "https://example.com/org/$r.git"
  done
  printf 'x\n' > "$TEST_TMPDIR/handoff.md"
  cat > "$TEST_TMPDIR/herdr" <<STUB
#!/bin/bash
if [ "\$1 \$2" = "pane list" ]; then cat "$TEST_TMPDIR/panes.json"; exit 0; fi
printf "%s\\n" "\$*" >> "$TEST_TMPDIR/calls"
if [ "\$1 \$2" = "tab create" ]; then printf '{"result":{"root_pane":{"pane_id":"p9"}}}'; fi
exit 0
STUB
  chmod +x "$TEST_TMPDIR/herdr"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_WORKSPACE_ID="wHere"
  CMD="$BATS_TEST_DIRNAME/../bin/herdr-spawn-session"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

panes() {  # panes <workspace:dir>... — the pane list herdr reports
  local items="" e
  for e in "$@"; do items="$items{\"workspace_id\":\"${e%%:*}\",\"cwd\":\"${e#*:}\"},"; done
  printf '{"result":{"panes":[%s]}}' "${items%,}" > "$TEST_TMPDIR/panes.json"
}

@test "同じリポジトリのタブが多いワークスペースに作る" {
  panes "wHere:$TEST_TMPDIR/app" "wApp:$TEST_TMPDIR/app" "wApp:$TEST_TMPDIR/app" "wOther:$TEST_TMPDIR/other"
  run "$CMD" "$TEST_TMPDIR/handoff.md" "#1 題" "$TEST_TMPDIR/app"
  [ "$status" -eq 0 ]
  grep -q -- "tab create --workspace wApp " "$TEST_TMPDIR/calls"
}

@test "同じリポジトリのタブがどこにも無ければ今のワークスペースに作る" {
  panes "wOther:$TEST_TMPDIR/other"
  run "$CMD" "$TEST_TMPDIR/handoff.md" "題" "$TEST_TMPDIR/app"
  [ "$status" -eq 0 ]
  grep -q -- "tab create --workspace wHere " "$TEST_TMPDIR/calls"
}

@test "数が並べば今のワークスペースを選ぶ" {
  panes "wHere:$TEST_TMPDIR/app" "wApp:$TEST_TMPDIR/app"
  run "$CMD" "$TEST_TMPDIR/handoff.md" "題" "$TEST_TMPDIR/app"
  grep -q -- "tab create --workspace wHere " "$TEST_TMPDIR/calls"
}

@test "git の外のディレクトリなら今のワークスペースに作る" {
  mkdir "$TEST_TMPDIR/plain"
  panes "wApp:$TEST_TMPDIR/plain"
  run "$CMD" "$TEST_TMPDIR/handoff.md" "題" "$TEST_TMPDIR/plain"
  grep -q -- "tab create --workspace wHere " "$TEST_TMPDIR/calls"
}

@test "pane list が壊れていても今のワークスペースに作る" {
  printf 'oops' > "$TEST_TMPDIR/panes.json"
  run "$CMD" "$TEST_TMPDIR/handoff.md" "題" "$TEST_TMPDIR/app"
  [ "$status" -eq 0 ]
  grep -q -- "tab create --workspace wHere " "$TEST_TMPDIR/calls"
}
