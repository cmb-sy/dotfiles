#!/usr/bin/env bats
# bin/herdr-progress: the request checklist and session timeline on the right
# (Cmd+Ctrl+Right).

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/bin/herdr-progress"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_PROGRESS_SELF="/x/herdr-progress"
  export HERDR_PROGRESS_ROOTS="$TEST_TMPDIR/acct"
  unset HERDR_PANE_ID HERDR_ACTIVE_PANE_ID
  cat > "$HERDR_BIN" <<EOF
#!/bin/bash
printf '%s\\n' "\$*" >> "$TEST_TMPDIR/calls"
case "\$1 \$2" in
  "pane get") printf '{"result":{"pane":{"pane_id":"%s","tab_id":"w1:t1","workspace_id":"w1","agent_status":"%s","agent_session":{"value":"s1"}}}}' "\$3" "\${FAKE_STATE:-idle}" ;;
  "pane list") printf '%s' "\${FAKE_PANES:-}" ;;
  "pane layout") printf '%s' '{"result":{"layout":{"panes":[{"pane_id":"w1:p2","rect":{"width":140}}]}}}' ;;
  "pane split") printf '%s' '{"result":{"pane":{"pane_id":"w1:p9"}}}'; exit "\${FAKE_SPLIT_EXIT:-0}" ;;
  "pane run") ;;
  *) printf '{"result":{"type":"ok"}}' ;;
esac
EOF
  chmod +x "$HERDR_BIN"
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  LOG="$TEST_TMPDIR/acct/projects/p/s1.jsonl"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

pane() { printf '{"pane_id":"%s","tab_id":"w1:t1","workspace_id":"w1","label":"%s","agent":"%s"}' "$1" "${2:-}" "${3:-}"; }
panes() { local IFS=,; export FAKE_PANES="{\"result\":{\"panes\":[$*]}}"; }

# user <text> <iso time> / assistant <text>: one transcript record each.
user() {
  python3 -c 'import json,sys;print(json.dumps({"type":"user","timestamp":sys.argv[2],"message":{"role":"user","content":sys.argv[1]}},ensure_ascii=False))' "$1" "$2" >> "$LOG"
}
assistant() {
  python3 -c 'import json,sys;print(json.dumps({"type":"assistant","timestamp":"2026-01-15T03:00:00Z","message":{"role":"assistant","content":[{"type":"text","text":sys.argv[1]}]}},ensure_ascii=False))' "$1" >> "$LOG"
}

@test "toggle: キーを押したペインのタブで、Claude のペインの右に約 34 桁で開く" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p3)"
  HERDR_ACTIVE_PANE_ID=w1:p3 run "$CMD" toggle
  [ "$status" -eq 0 ]
  # 140 columns: the Claude pane keeps 1 - 35/140 of it.
  grep -qxF "pane split w1:p2 --direction right --ratio 0.7500 --no-focus" "$TEST_TMPDIR/calls"
  grep -qxF "pane rename w1:p9 progress" "$TEST_TMPDIR/calls"
  grep -qxF "pane run w1:p9 exec '/x/herdr-progress' panel 'w1:p2'" "$TEST_TMPDIR/calls"
}

@test "toggle: このタブにあれば閉じるだけ、herdr の外では 1、引数違いは 2" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p9 progress)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" toggle
  [ "$status" -eq 0 ]
  grep -qxF "pane close w1:p9" "$TEST_TMPDIR/calls"
  [ "$(grep -c '^pane split' "$TEST_TMPDIR/calls")" -eq 0 ]
  run "$CMD" toggle
  [ "$status" -eq 1 ]
  run "$CMD"
  [ "$status" -eq 2 ]
}

# panel_run: draw the panel in a 30x36 pty, then q.
panel_run() {
  run python3 -c '
import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 36, 0, 0))
    os.execv(sys.argv[1], [sys.argv[1], "panel", "w1:p2"])
out = b""
def pump(seconds, until=None):
    global out
    end = time.time() + seconds
    while time.time() < end and not (until and until in out):
        try:
            if select.select([fd], [], [], 0.1)[0]:
                out += os.read(fd, 65536)
        except OSError:
            return
pump(5, "セッション".encode())
pump(0.4)
os.write(fd, b"q")
end = time.time() + 5
while not os.waitpid(pid, os.WNOHANG)[0] and time.time() < end:
    pump(0.1)
sys.stdout.write(out.decode())' "$CMD"
  plain="$(printf '%s' "$output" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\r' | sed 's/^│ //')"
}

@test "panel: 上に今の依頼とチェック、下にこのセッションの依頼を新しい順で、結論と commit を添える" {
  user "最初の依頼" "2026-01-15T01:00:00Z"
  assistant $'## 【完了】\n一つ目を終えた\n\ncommit して push 済み（abc1234）\n```\nexample deadbee push\n```'
  user "<command-name>/x</command-name>" "2026-01-15T01:30:00Z"
  user "二つ目の依頼" "2026-01-15T02:00:00Z"
  assistant $'## 【要判断】\n決めてほしい\n\n- [x] 調べる\n- [ ] 直す\n- [ ] 試す'
  panel_run
  printf '%s\n' "$plain" | grep -qxF "二つ目の依頼"
  [ "$(printf '%s\n' "$plain" | grep -E '^ (☑|☐) ' | tr '\n' '|')" = " ☑ 調べる| ☐ 直す| ☐ 試す|" ]
  printf '%s\n' "$plain" | grep -qE '^[0-9]{2}:[0-9]{2} 最初の依頼$'
  printf '%s\n' "$plain" | grep -qE '^  → 一つ目を終えた +abc1234$'
  # Commands are not requests; ids inside code blocks are not commits.
  [ "$(printf '%s\n' "$plain" | grep -c -e 'command-name' -e deadbee)" -eq 0 ]
}

@test "panel: 作業中は最初の未完了の項目に回る印を付ける" {
  user "依頼" "2026-01-15T01:00:00Z"
  assistant $'- [x] 一\n- [ ] 二\n- [ ] 三'
  FAKE_STATE=working panel_run
  printf '%s' "$output" | grep -qE $'\e\\[33m☐ 二 [⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]'
  [ "$(printf '%s\n' "$plain" | grep -cE '三 [⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]')" -eq 0 ]
}

@test "panel: ツールの結果や中断は依頼として数えない" {
  user "本当の依頼" "2026-01-15T01:00:00Z"
  python3 -c 'import json;print(json.dumps({"type":"user","timestamp":"2026-01-15T01:01:00Z","message":{"role":"user","content":[{"type":"tool_result","content":"x"}]}}))' >> "$LOG"
  user "[Request interrupted by user]" "2026-01-15T01:02:00Z"
  panel_run
  printf '%s\n' "$plain" | grep -qxF "本当の依頼"
  [ "$(printf '%s\n' "$plain" | grep -c -e interrupted -e tool_result)" -eq 0 ]
}
