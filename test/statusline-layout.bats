#!/usr/bin/env bats
# Tests for the assembly ([7]) of claude/statusline.sh: one line parted by
# " · ", the directory moving to a second line only when the line would not
# fit in $COLUMNS.

load "helpers/common"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  unset CLAUDE_CONFIG_DIR
  mkdir -p "$HOME/a-rather-long-repository-name"
  SCRIPT="$REPO_DIR/claude/statusline.sh"
}

run_statusline() {  # $1 = COLUMNS
  printf '{"model":{"display_name":"Opus"},"context_window":{"used_percentage":30,"context_window_size":200000},"workspace":{"current_dir":"%s"}}' \
    "$HOME/a-rather-long-repository-name" | COLUMNS="$1" "$SCRIPT" | sed 's/\x1b\[[0-9;]*m//g'
}

@test "幅に収まれば 1 行で、モデル・アカウントから始め、項目の間は · にして時計を出さない" {
  run run_statusline 200
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  printf '%s' "$output" | grep -qE '^Opus .* · Ctx 70% \(140k\)'
  printf '%s' "$output" | grep -qF '· '
  [ "$(printf '%s' "$output" | grep -c -e '│' -e '🕐')" -eq 0 ]
}

@test "収まらなければディレクトリだけを 2 行目に送る" {
  run run_statusline 40
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  printf '%s\n' "${lines[0]}" | grep -qE '^Opus .* · Ctx 70% \(140k\)'
  [ "$(printf '%s' "${lines[0]}" | grep -c 'a-rather-long')" -eq 0 ]
  printf '%s\n' "${lines[1]}" | grep -qF '~/a-rather-long-repository-name'
}

@test "COLUMNS が空なら 1 行のまま" {
  run run_statusline ""
  [ "${#lines[@]}" -eq 1 ]
}
