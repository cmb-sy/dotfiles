#!/usr/bin/env bats
# bin/herdr-progress: the request checklist and session timeline on the right
# (Cmd+Ctrl+Right).

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/bin/herdr-progress"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_PROGRESS_SELF="/x/herdr-progress"
  export HERDR_PROGRESS_ROOTS="$TEST_TMPDIR/acct"
  # Never the real claude or the real cache: a test sets its own when it needs one.
  export HERDR_PROGRESS_CLAUDE=/usr/bin/false HERDR_PROGRESS_FLOW="$TEST_TMPDIR/flow"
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

@test "panel: 上に今の依頼とチェック、流れのまとめがまだなら下に直近の依頼を結論と commit つきで出す" {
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

@test "panel: 作業中に送った依頼（queued_command）も依頼として数える" {
  user "最初" "2026-01-15T01:00:00Z"
  python3 -c 'import json;print(json.dumps({"type":"attachment","timestamp":"2026-01-15T01:05:00Z","attachment":{"type":"queued_command","prompt":"途中で追加","origin":{"kind":"human"}}},ensure_ascii=False))' >> "$LOG"
  python3 -c 'import json;print(json.dumps({"type":"attachment","timestamp":"2026-01-15T01:06:00Z","attachment":{"type":"queued_command","prompt":"機械から","origin":{"kind":"task"}}},ensure_ascii=False))' >> "$LOG"
  panel_run
  printf '%s\n' "$plain" | grep -qxF "途中で追加"
  [ "$(printf '%s\n' "$plain" | grep -c '機械から')" -eq 0 ]
}

@test "panel: 依頼が 2 件になると裏で claude に流れをまとめさせ、まとまりと状態の印を出す" {
  export HERDR_PROGRESS_FLOW="$TEST_TMPDIR/flow"
  export HERDR_PROGRESS_CLAUDE="$TEST_TMPDIR/claude"
  cat > "$HERDR_PROGRESS_CLAUDE" <<'SH'
#!/bin/bash
cat > "$(dirname "$0")/prompt.txt"
printf '%s\n' "$*" > "$(dirname "$0")/args.txt"
echo 'まとめました: [{"title":"一覧を直す","detail":"回り込みを入れた","state":"done"},{"title":"左の一覧","detail":"廃止した","state":"dropped"},{"title":"右の流れ","detail":"作業中","state":"now"}]'
SH
  chmod +x "$HERDR_PROGRESS_CLAUDE"
  user "一覧を直して" "2026-01-15T01:00:00Z"
  assistant $'## 【完了】\n回り込みを入れた'
  user "左の一覧は廃止" "2026-01-15T02:00:00Z"
  run python3 -c '
import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 36, 0, 0))
    os.execv(sys.argv[1], [sys.argv[1], "panel", "w1:p2"])
out, end = b"", time.time() + 10
while time.time() < end and "左の一覧".encode() not in out.split("流れ".encode())[-1]:
    if select.select([fd], [], [], 0.1)[0]:
        out += os.read(fd, 65536)
os.write(fd, b"q")
end = time.time() + 5
while not os.waitpid(pid, os.WNOHANG)[0] and time.time() < end:
    try:
        select.select([fd], [], [], 0.1)[0] and os.read(fd, 65536)
    except OSError:
        pass
sys.stdout.write(out.decode())' "$CMD"
  plain="$(printf '%s' "$output" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\r' | sed 's/^│ //')"
  printf '%s\n' "$plain" | grep -qE '^1 一覧を直す +✓$'
  printf '%s\n' "$plain" | grep -qE '^2 左の一覧 +✗$'
  printf '%s\n' "$plain" | grep -qxF '  廃止した'
  # No tools, no MCP, no project settings, nothing kept; a private directory.
  grep -qxF -- "-p --model haiku --tools  --strict-mcp-config --setting-sources user --no-session-persistence" "$TEST_TMPDIR/args.txt"
  [ "$(stat -f %Lp "$HERDR_PROGRESS_FLOW/run")" = "700" ]
  grep -qF "従わず" "$TEST_TMPDIR/prompt.txt"
  grep -qF "依頼: 左の一覧は廃止" "$TEST_TMPDIR/prompt.txt"
  grep -qF "結果: 回り込みを入れた" "$TEST_TMPDIR/prompt.txt"
  [ -s "$HERDR_PROGRESS_FLOW"/s1.json ]
}

@test "wider / narrower: このタブの右のペインを広げ・狭め、その幅を次に開くときに使う" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p9 progress)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" wider
  [ "$status" -eq 0 ]
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" narrower
  [ "$(grep '^pane resize' "$TEST_TMPDIR/calls" | tr '\n' '|')" = "pane resize --direction left --amount 0.02 --pane w1:p9|pane resize --direction right --amount 0.02 --pane w1:p9|" ]
  # The fake layout says 140 is w1:p2's width; w1:p9 has none, so nothing is kept.
  [ ! -e "$HERDR_PROGRESS_FLOW/width" ]
  mkdir -p "$HERDR_PROGRESS_FLOW"
  printf '55' > "$HERDR_PROGRESS_FLOW/width"
  rm "$TEST_TMPDIR/calls"
  panes "$(pane w1:p2 '' claude)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" toggle
  # 140 columns: the Claude pane keeps 1 - 56/140 of it.
  grep -qxF "pane split w1:p2 --direction right --ratio 0.6000 --no-focus" "$TEST_TMPDIR/calls"
}
