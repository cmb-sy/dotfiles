#!/usr/bin/env bats
# bin/herdr-spaces: repositories and today's tabs in a pane on the left (Cmd+Ctrl+Down).

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/bin/herdr-spaces"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_PANE_ID="w1:pk" HERDR_SPACES_SELF="/x/herdr-spaces"
  export HERDR_ISSUES_ORDER="$TEST_TMPDIR/order"
  export HERDR_SPACES_CURSOR="$TEST_TMPDIR/cursor"
  export HERDR_SPACES_ROOTS="$TEST_TMPDIR/acct"
  # 2026-01-15 12:00 local.
  NOW=$(date -j -f "%Y-%m-%d %H:%M:%S" "2026-01-15 12:00:00" +%s)
  export HERDR_SPACES_NOW="$NOW"
  cat > "$HERDR_BIN" <<EOF
#!/bin/bash
printf '%s\\n' "\$*" >> "$TEST_TMPDIR/calls"
case "\$1 \$2" in
  "pane get") printf '%s' '{"result":{"pane":{"pane_id":"w1:pk","tab_id":"w1:t1","workspace_id":"w1"}}}' ;;
  "pane list") printf '%s' "\${FAKE_PANES:-}" ;;
  "pane split") printf '%s' '{"result":{"pane":{"pane_id":"w1:p9"}}}'; exit "\${FAKE_SPLIT_EXIT:-0}" ;;
  "agent list") printf '%s' "\${FAKE_AGENTS:-}" ;;
  "workspace list") printf '%s' "\${FAKE_WS:-}" ;;
  "tab list") printf '%s' "\${FAKE_TABS:-}" ;;
  "pane run") ;;
  "pane move") printf '{"result":{"move_result":{"pane":{"pane_id":"%s:pm"}}}}' "\${5%%:*}" ;;
  *) printf '{"result":{"type":"ok"}}' ;;
esac
EOF
  chmod +x "$HERDR_BIN"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

pane() { printf '{"pane_id":"%s","tab_id":"w1:t1","workspace_id":"w1","label":"%s","agent":"%s"}' "$1" "${2:-}" "${3:-}"; }
panes() { local IFS=,; export FAKE_PANES="{\"result\":{\"panes\":[$*]}}"; }

# said <session> <seconds before now>: a transcript whose last record is that old.
said() {
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  printf '{"type":"assistant","timestamp":"%s"}\n' \
    "$(date -u -r $((NOW - $2)) +%Y-%m-%dT%H:%M:%S.000Z)" >> "$TEST_TMPDIR/acct/projects/p/$1.jsonl"
}

# ag <session> <tab id>
ag() { printf '{"agent_session":{"value":"%s"},"tab_id":"%s","workspace_id":"%s"}' "$1" "$2" "${2%%:*}"; }
# tab <tab id> <label> <state> [number] [focused]
tab() { printf '{"tab_id":"%s","workspace_id":"%s","label":"%s","agent_status":"%s","number":%s,"focused":%s}' "$1" "${1%%:*}" "$2" "$3" "${4:-1}" "${5:-false}"; }

@test "toggle: agent のペインの右に分けてから入れ替え、左に開いて名前を付ける" {
  panes "$(pane w1:p1)" "$(pane w1:p2 '' claude)" "$(pane w1:pk)"
  run "$CMD" toggle
  [ "$status" -eq 0 ]
  # No layout to size from: a fifth of the pane.
  grep -qxF "pane split w1:p2 --direction right --ratio 0.2 --no-focus" "$TEST_TMPDIR/calls"
  grep -qxF "pane swap --source-pane w1:p9 --target-pane w1:p2" "$TEST_TMPDIR/calls"
  grep -qxF "pane rename w1:p9 spaces" "$TEST_TMPDIR/calls"
  grep -qxF "pane run w1:p9 exec '/x/herdr-spaces' panel 'w1:p2'" "$TEST_TMPDIR/calls"
}

@test "toggle: このタブにあれば閉じるだけ、分割に失敗すれば 1" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p9 spaces)" "$(pane w1:pk)"
  run "$CMD" toggle
  [ "$status" -eq 0 ]
  grep -qxF "pane close w1:p9" "$TEST_TMPDIR/calls"
  [ "$(grep -c '^pane split' "$TEST_TMPDIR/calls")" -eq 0 ]
  rm "$TEST_TMPDIR/calls"
  panes "$(pane w1:p2 '' claude)" "$(pane w1:pk)"
  FAKE_SPLIT_EXIT=1 run "$CMD" toggle
  [ "$status" -eq 1 ]
  [ "$(grep -c '^pane swap' "$TEST_TMPDIR/calls")" -eq 0 ]
}

@test "toggle: herdr の外では 1、引数違いは 2" {
  HERDR_PANE_ID= run "$CMD" toggle
  [ "$status" -eq 1 ]
  run "$CMD"
  [ "$status" -eq 2 ]
}

# panel_run <keys after the list shows>: run the panel in a 20x30 pty.
panel_run() {
  run python3 -c '
import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 20, 30, 0, 0))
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
pump(5, "│".encode())
for k in sys.argv[2:]:
    os.write(fd, k.encode().decode("unicode_escape").encode())
    pump(0.5)
os.write(fd, b"q")
end = time.time() + 5
while not os.waitpid(pid, os.WNOHANG)[0] and time.time() < end:
    pump(0.1)
sys.stdout.write(out.decode())' "$CMD" "$@"
  plain="$(printf '%s' "$output" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\r')"
}

@test "panel: リポジトリは issue 一覧と同じ固定の順で全部出し、その下に今日のタブだけを絵文字なしで herdr の順に並べ、今いるタブにカーソルを置く" {
  printf '%s\n' beta alpha > "$HERDR_ISSUES_ORDER"
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"🤖alpha","number":1},{"workspace_id":"w2","label":"beta","number":2},{"workspace_id":"w3","label":"gamma","number":3},{"workspace_id":"w4","label":"delta","number":4},{"workspace_id":"w9","label":"📋 issue 一覧","number":9}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t2 '🔥修正 A' idle 2),$(tab w1:t1 '先' idle 1 true),$(tab w2:t1 '作業 B' working),$(tab w3:t1 gone idle),$(tab w4:t1 '📤old' idle),$(tab w9:t1 board idle)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w2:t1),$(ag s4 w4:t1),$(ag s9 w9:t1)]}}"
  said s1 60
  said s2 600
  said s3 120
  # s4: yesterday only, so its tab stays out while its repository stays in.
  said s4 $((13 * 3600))
  panel_run
  rows="$(printf '%s\n' "$plain" | grep -E 'alpha|beta|gamma|delta|修正|作業|先|gone|board|old' | sed -E 's/ *│$//; s/ +/ /g; s/[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/*/' | tr '\n' '|')"
  # Fixed order from the file, then the rest; tabs by number without markers;
  # delta shows with no tab (nothing today); no tab without an agent; no board.
  [ "$rows" = " beta| * 作業 B| alpha| ○ 先| ○ 修正 A| delta|" ]
  # The tab in view carries the cursor.
  printf '%s' "$output" | grep -qF $'\e[1;7m ○ 先'
  [ "$(printf '%s\n' "$plain" | grep -c '│$')" -ge 5 ]
}

@test "panel: クリックしたタブへ移り、一覧もついていく" {
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p2","tab_id":"w1:t2","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude"}]}}'
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2)]}}"
  said s1 60
  said s2 120
  # Rows: 1 heading, 2 one, 3 two.
  panel_run '\x1b[<0;5;3M'
  grep -qxF "tab focus w1:t2" "$TEST_TMPDIR/calls"
  grep -qxF "pane move w1:pk --tab w1:t2 --split right --target-pane w1:p2 --ratio 0.2 --no-focus" "$TEST_TMPDIR/calls"
  # herdr renames a moved pane; the swap uses the new id.
  grep -qxF "pane swap --source-pane w1:pm --target-pane w1:p2" "$TEST_TMPDIR/calls"
  grep -qxF "pane focus --direction right --pane w1:pm" "$TEST_TMPDIR/calls"
}


@test "panel: Claude のタブが無ければそう出す" {
  export FAKE_WS='{"result":{"workspaces":[]}}' FAKE_AGENTS='{"result":{"agents":[]}}' FAKE_TABS='{"result":{"tabs":[]}}'
  panel_run
  printf '%s' "$plain" | grep -qF "No Claude tabs"
}

@test "wider / narrower: このタブの一覧のペインを右と左へ 1 段ずつ広げ・狭める" {
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p2","tab_id":"w1:t1","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:pl","tab_id":"w1:t1","workspace_id":"w1","label":"spaces"}]}}'
  run "$CMD" wider
  [ "$status" -eq 0 ]
  run "$CMD" narrower
  [ "$(grep '^pane resize' "$TEST_TMPDIR/calls" | tr '\n' '|')" = "pane resize --direction right --amount 0.02 --pane w1:pl|pane resize --direction left --amount 0.02 --pane w1:pl|" ]
}



@test "next / prev: カーソルだけを一覧の順に動かし、端で反対へ回り、タブは開かない" {
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2),$(tab w1:t3 three idle 3)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w1:t3)]}}"
  said s1 60
  said s2 60
  said s3 60
  # herdr's "focused" says t1, but the key was pressed in t2: the cursor starts there.
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t2 run "$CMD" next
  [ "$status" -eq 0 ]
  [ "$(cat "$HERDR_SPACES_CURSOR")" = "w1:t3" ]
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t2 run "$CMD" next
  [ "$(cat "$HERDR_SPACES_CURSOR")" = "w1:t1" ]
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t2 run "$CMD" prev
  [ "$(cat "$HERDR_SPACES_CURSOR")" = "w1:t3" ]
  # Nothing was opened or moved.
  [ "$(grep -c -e '^tab focus' -e '^pane move' -e '^pane get' "$TEST_TMPDIR/calls")" -eq 0 ]
}

@test "open: カーソルのタブを開き、このタブの一覧を連れていき、カーソルを戻す" {
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:pl","tab_id":"w1:t1","workspace_id":"w1","label":"spaces"},{"pane_id":"w1:p3","tab_id":"w1:t3","workspace_id":"w1","agent":"claude"}]}}'
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2),$(tab w1:t3 three idle 3)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w1:t3)]}}"
  said s1 60
  said s2 60
  said s3 60
  printf 'w1:t3' > "$HERDR_SPACES_CURSOR"
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t1 run "$CMD" open
  [ "$status" -eq 0 ]
  grep -qxF "pane move w1:pl --tab w1:t3 --split right --target-pane w1:p3 --ratio 0.2 --no-focus" "$TEST_TMPDIR/calls"
  grep -qxF "tab focus w1:t3" "$TEST_TMPDIR/calls"
  grep -qxF "pane focus --direction right --pane w1:pm" "$TEST_TMPDIR/calls"
  [ ! -s "$HERDR_SPACES_CURSOR" ]
}

@test "open: 先のタブに一覧があれば動かさずその右へ入力を移し、カーソルが無ければ何もしない" {
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:pl","tab_id":"w1:t1","workspace_id":"w1","label":"spaces"},{"pane_id":"w1:p2","tab_id":"w1:t2","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:pm2","tab_id":"w1:t2","workspace_id":"w1","label":"spaces"}]}}'
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2),$(tab w1:t3 three idle 3)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w1:t3)]}}"
  said s1 60
  said s2 60
  said s3 60
  printf 'w1:t2' > "$HERDR_SPACES_CURSOR"
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t1 run "$CMD" open
  [ "$(grep -c '^pane move' "$TEST_TMPDIR/calls")" -eq 0 ]
  grep -qxF "pane focus --direction right --pane w1:pm2" "$TEST_TMPDIR/calls"
  rm "$TEST_TMPDIR/calls"
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t1 run "$CMD" open
  [ "$status" -eq 0 ]
  [ "$(grep -c '^tab focus' "$TEST_TMPDIR/calls")" -eq 0 ]
}

@test "panel: Cmd+Opt+Up/Down で動かしたカーソルを、今いるタブより優先して出す" {
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2),$(tab w1:t3 three idle 3)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w1:t3)]}}"
  said s1 60
  said s2 60
  said s3 60
  printf 'w1:t3' > "$HERDR_SPACES_CURSOR"
  # The view has not moved since the cursor was set.
  printf 'w1:t1' > "$(dirname "$HERDR_SPACES_CURSOR")/home"
  panel_run
  printf '%s' "$output" | grep -qF $'\e[1;7m ○ three'
}

@test "next: 一覧が書いた並びがあれば herdr に聞かずにその並びでカーソルを動かす" {
  mkdir -p "$TEST_TMPDIR/c"
  export HERDR_SPACES_CURSOR="$TEST_TMPDIR/c/cursor"
  printf 'w1:t5\nw1:t7\nw1:t9' > "$TEST_TMPDIR/c/ids"
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t7 run "$CMD" next
  [ "$status" -eq 0 ]
  [ "$(cat "$HERDR_SPACES_CURSOR")" = "w1:t9" ]
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "herdr-spaces-step: 一覧の並びと今のタブのファイルだけでカーソルを動かし、端で回る" {
  export HERDR_SPACES_DIR="$TEST_TMPDIR/d"
  mkdir -p "$HERDR_SPACES_DIR"
  printf 'w1:t1\nw1:t2\nw2:t1\n' > "$HERDR_SPACES_DIR/ids"
  printf 'w1:t2' > "$HERDR_SPACES_DIR/home"
  run "$REPO_DIR/bin/herdr-spaces-step" next
  [ "$status" -eq 0 ]
  [ "$(cat "$HERDR_SPACES_DIR/cursor")" = "w2:t1" ]
  run "$REPO_DIR/bin/herdr-spaces-step" next
  [ "$(cat "$HERDR_SPACES_DIR/cursor")" = "w1:t1" ]
  run "$REPO_DIR/bin/herdr-spaces-step" prev
  [ "$(cat "$HERDR_SPACES_DIR/cursor")" = "w2:t1" ]
  [ ! -e "$TEST_TMPDIR/calls" ]
  [ "$(ls "$HERDR_SPACES_DIR" | grep -c 'cursor\.')" -eq 0 ]
}

@test "herdr-spaces-step: 並びが古ければ herdr-spaces に任せ、引数違いは 2" {
  export HERDR_SPACES_DIR="$TEST_TMPDIR/d" HERDR_SPACES_CURSOR="$TEST_TMPDIR/d/cursor"
  mkdir -p "$HERDR_SPACES_DIR"
  printf 'w9:t9\n' > "$HERDR_SPACES_DIR/ids"
  touch -t 202001010000 "$HERDR_SPACES_DIR/ids"
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2)]}}"
  said s1 60
  said s2 60
  HERDR_PANE_ID= HERDR_ACTIVE_TAB_ID=w1:t1 run "$REPO_DIR/bin/herdr-spaces-step" next
  [ "$(cat "$HERDR_SPACES_DIR/cursor")" = "w1:t2" ]
  run "$REPO_DIR/bin/herdr-spaces-step" sideways
  [ "$status" -eq 2 ]
}

@test "panel: 見ているタブがほかの手段で変わったら古いカーソルを捨て、今のタブを home に書く" {
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha","number":1}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle 1 true),$(tab w1:t2 two idle 2)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2)]}}"
  said s1 60
  said s2 60
  printf 'w1:t2' > "$HERDR_SPACES_CURSOR"
  printf 'w1:t2' > "$(dirname "$HERDR_SPACES_CURSOR")/home"
  panel_run
  printf '%s' "$output" | grep -qF $'\e[1;7m ○ one'
  [ "$(cat "$(dirname "$HERDR_SPACES_CURSOR")/home")" = "w1:t1" ]
  [ ! -s "$HERDR_SPACES_CURSOR" ]
}
