#!/usr/bin/env bats
# claude/hooks/stop.sh: a normal stop resets this pane's auto-continue counter
# (the one stop-failure-handler.sh caps at 3), and only this pane's.

load "helpers/common"

SCRIPT="${BATS_TEST_DIRNAME}/../claude/hooks/stop.sh"

setup() {
  FAKE_HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$FAKE_HOME/.claude"
  OWN="$FAKE_HOME/.claude/stop-failure-continue-wA_p9.count"
  OTHER="$FAKE_HOME/.claude/stop-failure-continue-wB_p1.count"
  echo 2 > "$OWN"
  echo 2 > "$OTHER"
}

run_stop() {  # $1 = HERDR_PANE_ID (may be empty)
  run env HOME="$FAKE_HOME" CLAUDE_DONE_NOTIFY=0 HERDR_PANE_ID="$1" bash "$SCRIPT" <<< '{"transcript_path":"/x/t.jsonl"}'
}

@test "正常終了でこのペインの自動 continue カウンタを消す" {
  run_stop "wA:p9"
  [ "$status" -eq 0 ]
  n=$(ls "$FAKE_HOME/.claude" | grep -c 'wA_p9') || n=0
  [ "$n" -eq 0 ]
}

@test "他のペインのカウンタは消さない" {
  run_stop "wA:p9"
  [ "$status" -eq 0 ]
  [ -f "$OTHER" ]
}

@test "HERDR_PANE_ID が無ければカウンタに触れない" {
  run_stop ""
  [ "$status" -eq 0 ]
  [ -f "$OWN" ]
  [ -f "$OTHER" ]
}

# A stub osascript records the AppleScript it was given.
run_notify() {  # $1 = hook input
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nprintf "%%s\\n" "$2" >> "%s/osa"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/bin/osascript"
  chmod +x "$BATS_TEST_TMPDIR/bin/osascript"
  run env HOME="$FAKE_HOME" CLAUDE_NOTIFY_SOUND_FLAG="$BATS_TEST_TMPDIR/flag" PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash "$SCRIPT" <<< "$1"
  wait
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$BATS_TEST_TMPDIR/osa" ] && break; sleep 0.2; done
}

@test "終わると、フォルダ名と返答の 1 行目で音なしの通知を出す" {
  run_notify '{"cwd":"/x/dotfiles","last_assistant_message":"`【完了】`\n\n本文 \"引用\""}'
  grep -qF 'display notification "【完了】" with title "Claude Code: dotfiles"' "$BATS_TEST_TMPDIR/osa"
  [ "$(grep -c 'sound name' "$BATS_TEST_TMPDIR/osa")" -eq 0 ]
}

@test "返答が無ければ「応答が終わった」と出す" {
  run_notify '{"cwd":"/x/obsidian"}'
  grep -qF 'display notification "応答が終わった"' "$BATS_TEST_TMPDIR/osa"
}

@test "引用符は通知の文を壊さない" {
  run_notify '{"cwd":"/x/a","last_assistant_message":"say \"hi\""}'
  grep -qF 'display notification "say \"hi\""' "$BATS_TEST_TMPDIR/osa"
}

@test "印のファイルがあれば、通知に音を付ける" {
  : > "$BATS_TEST_TMPDIR/flag"
  run_notify '{"cwd":"/x/a","last_assistant_message":"done"}'
  grep -qF 'display notification "done" with title "Claude Code: a" sound name "Glass"' "$BATS_TEST_TMPDIR/osa"
}

@test "claude-notify-sound は押すたびに音のあり・なしを入れ替える" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/osascript"
  chmod +x "$BATS_TEST_TMPDIR/bin/osascript"
  T="${BATS_TEST_DIRNAME}/../bin/claude-notify-sound"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" CLAUDE_NOTIFY_SOUND_FLAG="$BATS_TEST_TMPDIR/s/flag" "$T"
  [ "$output" = "on" ]
  [ -e "$BATS_TEST_TMPDIR/s/flag" ]
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" CLAUDE_NOTIFY_SOUND_FLAG="$BATS_TEST_TMPDIR/s/flag" "$T"
  [ "$output" = "off" ]
  [ ! -e "$BATS_TEST_TMPDIR/s/flag" ]
}
