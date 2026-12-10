#!/usr/bin/env bats
# 空きが基準を切ったか、前回の片付けから日数が過ぎたら、キャッシュを片付ける。片付けても足りなければ通知する。空きを返す偽のコマンドと、呼ばれたことを書く偽の uv・npm・pnpm で検査する。

load "helpers/common"
bats_require_minimum_version 1.5.0

NOW=1772366400
DAY=86400

setup() {
  make_tmpdir
  mkdir -p "$TEST_TMPDIR/bin"
  # Free space in GB comes from a file; a cleaner may raise it.
  echo 50 > "$TEST_TMPDIR/free"
  cat > "$TEST_TMPDIR/free-gb" <<EOF
#!/bin/bash
cat "$TEST_TMPDIR/free"
EOF
  for tool in uv npm pnpm; do
    cat > "$TEST_TMPDIR/bin/$tool" <<EOF
#!/bin/bash
echo "$tool \$*" >> "$TEST_TMPDIR/calls"
[ -n "\${FREED_BY:-}" ] && [ "\$FREED_BY" = "$tool" ] && echo "\${FREED_TO}" > "$TEST_TMPDIR/free"
[ "\${FAIL_TOOL:-}" = "$tool" ] && exit 1
exit 0
EOF
  done
  cat > "$TEST_TMPDIR/notify" <<EOF
#!/bin/bash
echo "\$*" >> "$TEST_TMPDIR/notified"
EOF
  chmod +x "$TEST_TMPDIR"/bin/* "$TEST_TMPDIR/free-gb" "$TEST_TMPDIR/notify"
  export PATH="$TEST_TMPDIR/bin:/usr/bin:/bin"
  export DISK_GUARD_FREE_CMD="$TEST_TMPDIR/free-gb"
  export DISK_GUARD_NOTIFY="$TEST_TMPDIR/notify"
  export DISK_GUARD_STATE="$TEST_TMPDIR/last"
  export DISK_GUARD_NOW="$NOW"
  export DISK_GUARD_DOCKER="$TEST_TMPDIR/none"
  CMD="$BATS_TEST_DIRNAME/../bin/disk-guard"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

calls() { cat "$TEST_TMPDIR/calls" 2>/dev/null; }

@test "plenty of space and a recent cleanup do nothing" {
  echo $((NOW - DAY)) > "$DISK_GUARD_STATE"
  run "$CMD"
  [ "$status" -eq 0 ]
  [ ! -e "$TEST_TMPDIR/calls" ]
  [ ! -e "$TEST_TMPDIR/notified" ]
}

@test "a week since the last cleanup runs every cleaner and records the time" {
  echo $((NOW - 7 * DAY - 1)) > "$DISK_GUARD_STATE"
  run "$CMD"
  [ "$status" -eq 0 ]
  calls | grep -qF "uv cache prune"
  calls | grep -qF "npm cache clean --force"
  calls | grep -qF "pnpm store prune"
  [ "$(cat "$DISK_GUARD_STATE")" = "$NOW" ]
  [ ! -e "$TEST_TMPDIR/notified" ]
}

@test "no record counts as overdue" {
  run "$CMD"
  [ "$(calls | grep -c .)" -eq 3 ]
}

@test "low space cleans at once even after a recent cleanup, and is quiet when that frees enough" {
  echo $((NOW - 60)) > "$DISK_GUARD_STATE"
  echo 12 > "$TEST_TMPDIR/free"
  FREED_BY=uv FREED_TO=40 run "$CMD"
  [ "$status" -eq 0 ]
  calls | grep -qF "uv cache prune"
  [ ! -e "$TEST_TMPDIR/notified" ]
  echo "$output" | grep -qF "12GB → 40GB"
}

@test "still low after cleaning sends a notice" {
  echo 12 > "$TEST_TMPDIR/free"
  run "$CMD"
  [ "$status" -eq 0 ]
  grep -qF "12GB" "$TEST_TMPDIR/notified"
}

@test "a failing cleaner does not stop the others" {
  FAIL_TOOL=uv run "$CMD"
  [ "$status" -eq 0 ]
  calls | grep -qF "pnpm store prune"
  echo "$output" | grep -qF "uv: 失敗"
}

@test "a missing tool is skipped" {
  rm "$TEST_TMPDIR/bin/pnpm"
  run "$CMD"
  [ "$status" -eq 0 ]
  [ "$(calls | grep -c .)" -eq 2 ]
}

@test "an unreadable free space fails without cleaning" {
  printf 'x\n' > "$TEST_TMPDIR/free"
  run "$CMD"
  [ "$status" -ne 0 ]
  [ ! -e "$TEST_TMPDIR/calls" ]
}
