#!/usr/bin/env bats
# bin/herdr-spaces: today's spaces in a pane on the left (Cmd+Ctrl+Down).

load "helpers/common"

setup() {
  make_tmpdir
  CMD="$REPO_DIR/bin/herdr-spaces"
  export HERDR_BIN="$TEST_TMPDIR/herdr" HERDR_PANE_ID="w1:pk" HERDR_SPACES_SELF="/x/herdr-spaces"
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

# ag <session> <tab id>, tab <tab id> <label> <state>
ag() { printf '{"agent_session":{"value":"%s"},"tab_id":"%s","workspace_id":"%s"}' "$1" "$2" "${2%%:*}"; }
tab() { printf '{"tab_id":"%s","workspace_id":"%s","label":"%s","agent_status":"%s"}' "$1" "${1%%:*}" "$2" "$3"; }

@test "toggle: agent のペインの右に分けてから入れ替え、左に開いて名前を付ける" {
  panes "$(pane w1:p1)" "$(pane w1:p2 '' claude)" "$(pane w1:pk)"
  run "$CMD" toggle
  [ "$status" -eq 0 ]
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

@test "panel: 今日動いた space を新しい順に見出しにし、その下に今日のタブを状態つきで並べる" {
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"🤖alpha"},{"workspace_id":"w2","label":"beta"}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 '🔥修正 A' idle),$(tab w1:t2 old idle),$(tab w2:t1 '作業 B' working)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2),$(ag s3 w2:t1)]}}"
  said s1 3600
  said s2 $((13 * 3600))
  said s3 120
  panel_run
  rows="$(printf '%s\n' "$plain" | grep -v '^ *│ *$' | grep -E 'alpha|beta|修正|作業|old' | sed -E 's/ +│$//; s/ +/ /g; s/[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/*/' | tr '\n' '|')"
  # Newest first; tab names keep their marker emoji; no times.
  [ "$rows" = " beta| * 作業 B| alpha| ○ 🔥修正 A|" ]
  # A line down the right edge only.
  [ "$(printf '%s\n' "$plain" | grep -c '│$')" -ge 5 ]
  [ "$(printf '%s' "$output" | grep -c -e '╭' -e '╰')" -eq 0 ]
}

@test "panel: j と Enter で次のタブへ移り、クリックしたタブへも移り、一覧もついていく" {
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p2","tab_id":"w1:t2","workspace_id":"w1","agent":"claude"},{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","agent":"claude"}]}}'
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"alpha"}]}}'
  export FAKE_TABS="{\"result\":{\"tabs\":[$(tab w1:t1 one idle),$(tab w1:t2 two idle)]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$(ag s1 w1:t1),$(ag s2 w1:t2)]}}"
  said s1 60
  said s2 120
  # Rows: 1 heading, 2 one, 3 two.
  panel_run 'j' '\r' '\x1b[<0;5;2M'
  [ "$(grep '^tab focus' "$TEST_TMPDIR/calls" | tr '\n' '|')" = "tab focus w1:t2|tab focus w1:t1|" ]
  # Focus ends on the Claude pane right of the list.
  grep -qxF "pane focus --direction right --pane w1:pm" "$TEST_TMPDIR/calls"
  # The pane goes along: moved beside the agent pane, then swapped to its left.
  grep -qxF "pane move w1:pk --tab w1:t2 --split right --target-pane w1:p2 --ratio 0.2 --no-focus" "$TEST_TMPDIR/calls"
  # herdr renames a moved pane; the swap and the next move use the new id.
  grep -qxF "pane swap --source-pane w1:pm --target-pane w1:p2" "$TEST_TMPDIR/calls"
  grep -qxF "pane move w1:pm --tab w1:t1 --split right --target-pane w1:p1 --ratio 0.2 --no-focus" "$TEST_TMPDIR/calls"
}

@test "panel: 今日動いたものが無ければそう出す" {
  export FAKE_WS='{"result":{"workspaces":[]}}' FAKE_AGENTS='{"result":{"agents":[]}}' FAKE_TABS='{"result":{"tabs":[]}}'
  panel_run
  printf '%s' "$plain" | grep -qF "Nothing ran today"
}
