#!/usr/bin/env bats
# bin/herdr-progress: the time and the Claude agent's state on the right
# (Cmd+Ctrl+Right).

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/bin/herdr-progress"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_PROGRESS_SELF="/x/herdr-progress"
  # Never the real cache.
  export HERDR_PROGRESS_FLOW="$TEST_TMPDIR/flow"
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
}

teardown() { rm -rf "$TEST_TMPDIR"; }

pane() { printf '{"pane_id":"%s","tab_id":"w1:t1","workspace_id":"w1","label":"%s","agent":"%s"}' "$1" "${2:-}" "${3:-}"; }
panes() { local IFS=,; export FAKE_PANES="{\"result\":{\"panes\":[$*]}}"; }

@test "toggle: キーを押したペインのタブで、Claude のペインの右に約 16 桁で開く" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p3)"
  HERDR_ACTIVE_PANE_ID=w1:p3 run "$CMD" toggle
  [ "$status" -eq 0 ]
  # 140 columns: the Claude pane keeps 1 - 17/140 of it.
  grep -qxF "pane split w1:p2 --direction right --ratio 0.8786 --no-focus" "$TEST_TMPDIR/calls"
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
pump(5, ":".encode())
pump(0.4)
os.write(fd, b"q")
end = time.time() + 5
while not os.waitpid(pid, os.WNOHANG)[0] and time.time() < end:
    pump(0.1)
sys.stdout.write(out.decode())' "$CMD"
  plain="$(printf '%s' "$output" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\r' | sed 's/^│ //')"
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


@test "panel: 今の時刻と agent の状態を 1 行に出し、working は回る印にする" {
  FAKE_STATE=working panel_run
  printf '%s\n' "$plain" | grep -qE '[0-9]{2}:[0-9]{2}  .+ working'
  printf '%s' "$output" | grep -qE $'\e\\[1;33m[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏] working'
  FAKE_STATE=idle panel_run
  printf '%s' "$output" | grep -qF $'\e[1;32m○ idle'
  [ "$(printf '%s\n' "$plain" | grep -c -e 流れ -e 依頼)" -eq 0 ]
}

flow_py() {  # flow_py <python expression over m> — runs against the script's functions
  python3 -I -c "
import sys, types
src = open(sys.argv[1], encoding='utf-8').read().replace('if __name__ == \"__main__\":', 'if False:')
m = types.ModuleType('hp'); exec(compile(src, 'hp', 'exec'), m.__dict__)
print($1)" "$CMD"
}

@test "panel: 状態の下にゴール、続けて済んだ数と段を出し、段は印の後ろで折り返す" {
  export HERDR_PROGRESS_FLOW="$TEST_TMPDIR/flow-root"
  mkdir -p "$HERDR_PROGRESS_FLOW/flow"
  printf '%s' '{"title":"番号を出す","steps":[{"state":"done","text":"一二三四五六七八九十"},{"state":"now","text":"今の段"},{"state":"next","text":"次"}]}' \
    > "$HERDR_PROGRESS_FLOW/flow/s-1.json"
  run flow_py "'\n'.join(m.flow_rows(m.read_flow('s-1'), 12))"
  [ "$status" -eq 0 ]
  plain="$(printf '%s\n' "$output" | sed -E 's/\x1b\[[0-9;]*m//g')"
  [ "$(printf '%s\n' "$plain" | sed -n 2,3p | tr '\n' '|')" = "GOAL|番号を出す|" ]
  printf '%s\n' "$plain" | grep -qxF "STEPS  1/3"
  # 12 columns: the icon and a space, then 10 columns of text; the rest hangs under it.
  printf '%s\n' "$plain" | grep -qxF "✓ 一二三四五"
  printf '%s\n' "$plain" | grep -qxF "  六七八九十"
  grep -qF $'\e[1;33m▶\e[0m \e[1;33m今の段' <<<"$output"
  printf '%s\n' "$plain" | grep -qxF "· 次"
  # Without a title the goal says so.
  printf '%s' '{"steps":[{"state":"now","text":"x"}]}' > "$HERDR_PROGRESS_FLOW/flow/s-3.json"
  run flow_py "'\n'.join(m.flow_rows(m.read_flow('s-3'), 20))"
  [[ "$output" == *"（ゴール未設定）"* ]]
}

@test "panel: 流れのファイルが無い・壊れている・id に / を含むときは何も足さない" {
  export HERDR_PROGRESS_FLOW="$TEST_TMPDIR/flow-root"
  mkdir -p "$HERDR_PROGRESS_FLOW/flow"
  printf '{bad' > "$HERDR_PROGRESS_FLOW/flow/s-2.json"
  run flow_py "[m.read_flow('none'), m.read_flow('s-2'), m.read_flow('../s-2'), m.flow_rows(None, 10)]"
  [ "$output" = "[None, None, None, []]" ]
}
