#!/usr/bin/env bats
# bin/herdr-progress: the uncommitted changes of the Claude pane's repository
# on the right (Cmd+Ctrl+Right).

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
  "pane get") printf '{"result":{"pane":{"pane_id":"%s","tab_id":"w1:t1","workspace_id":"w1","cwd":"%s","agent_status":"%s"}}}' "\$3" "\${FAKE_CWD:-/nonexistent}" "\${FAKE_STATE:-idle}" ;;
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

@test "toggle: キーを押したペインのタブで、Claude のペインの右に 4 割の幅で開く" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p3)"
  HERDR_ACTIVE_PANE_ID=w1:p3 run "$CMD" toggle
  [ "$status" -eq 0 ]
  grep -qxF "pane split w1:p2 --direction right --ratio 0.6000 --no-focus" "$TEST_TMPDIR/calls"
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

# panel_run [keys]: draw the panel in a 30x36 pty, send the keys, then Ctrl+C.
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
pump(5, "│".encode())
pump(0.5)
if sys.argv[2]:
    out = b""
    os.write(fd, sys.argv[2].encode().decode("unicode_escape").encode())
    pump(0.8)
os.write(fd, b"\x03")
end = time.time() + 5
while not os.waitpid(pid, os.WNOHANG)[0] and time.time() < end:
    pump(0.1)
sys.stdout.write(out.decode())' "$CMD" "${1:-}"
  plain="$(printf '%s' "$output" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -d '\r' | sed 's/^│ //; s/ *$//')"
}

# repo: one commit of a.txt (one..five) and b.txt, then a.txt changed, b.txt
# changed earlier, and an untracked file older still.
repo() {
  FAKE_CWD="$(make_tmp_git_repo)"
  export FAKE_CWD
  printf 'one\ntwo\nthree\nfour\nfive\n' > "$FAKE_CWD/a.txt"
  printf 'x\n' > "$FAKE_CWD/b.txt"
  git -C "$FAKE_CWD" add -A
  git -C "$FAKE_CWD" -c user.email="test@example.com" -c user.name="test" commit -q -m files
  printf 'one\nTWO\nthree\nfour\nfive\nsix\n' > "$FAKE_CWD/a.txt"
  printf 'y\n' > "$FAKE_CWD/b.txt"
  printf '新しい\n' > "$FAKE_CWD/新.md"
  touch -t 202601010003 "$FAKE_CWD/a.txt"
  touch -t 202601010002 "$FAKE_CWD/b.txt"
  touch -t 202601010001 "$FAKE_CWD/新.md"
}

@test "wider / narrower: このタブの右のペインを広げ・狭め、その幅を次に開くときに使う" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p9 progress)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" wider
  [ "$status" -eq 0 ]
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" narrower
  [ "$(grep '^pane resize' "$TEST_TMPDIR/calls" | tr '\n' '|')" = "pane resize --direction left --amount 0.02 --pane w1:p9|pane resize --direction right --amount 0.02 --pane w1:p9|" ]
  # The fake layout says 140 is w1:p2's width; w1:p9 has none, so nothing is kept.
  [ ! -e "$HERDR_PROGRESS_FLOW/width-diff" ]
  mkdir -p "$HERDR_PROGRESS_FLOW"
  printf '30' > "$HERDR_PROGRESS_FLOW/width-diff"
  rm "$TEST_TMPDIR/calls"
  panes "$(pane w1:p2 '' claude)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" toggle
  # 140 columns: the Claude pane keeps 1 - 31/140 of it.
  grep -qxF "pane split w1:p2 --direction right --ratio 0.7786 --no-focus" "$TEST_TMPDIR/calls"
}

@test "panel: 変えたファイルを新しい順に並べ、一番新しいファイルの全体を変更に色を付けて出す" {
  repo
  panel_run
  rm -rf "$FAKE_CWD"
  printf '%s\n' "$plain" | grep -qxF "3 ファイル  +4 -2"
  # Newest first; the untracked file counts as new.
  [ "$(printf '%s\n' "$plain" | sed -n 2,4p | sed -E 's/ +/ /g' | tr '\n' '|')" = "▶ a.txt +2 -1| b.txt +1 -1| 新.md 新規 +1|" ]
  # The agent's state at the right end of the chosen file's name.
  printf '%s\n' "$plain" | grep -qE '^a\.txt ［全体］ +○ idle$'
  printf '%s' "$output" | grep -qF $'\e[1;32m○ idle'
  # The whole file: unchanged lines too, the old line beside the new one.
  [ "$(printf '%s\n' "$plain" | grep -E '^ +[0-9]+ ' | sed -E 's/^ +//' | tr '\n' '|')" = "1   one|2 - two|2 + TWO|3   three|4   four|5   five|6 + six|" ]
  printf '%s' "$output" | grep -qF $'\e[38;5;114m+ TWO'
  printf '%s' "$output" | grep -qF $'\e[38;5;210m- two'
  # Nothing of the old panel.
  [ "$(printf '%s\n' "$plain" | grep -c -e '[0-9][0-9]:[0-9][0-9]' -e GOAL -e STEPS)" -eq 0 ]
}

@test "panel: f で変わった行だけにし、→ で次のファイルを選ぶ" {
  repo
  panel_run 'f'
  printf '%s\n' "$plain" | grep -qE '^a\.txt ［差分］ '
  # q no longer closes the panel: it is still drawing after one.
  FAKE_STATE=working panel_run 'qf'
  printf '%s\n' "$plain" | grep -qE '^a\.txt ［差分］ +● working$'
  # The changed lines alone, a blank row between the two runs.
  [ "$(printf '%s\n' "$plain" | sed -n '/［差分］/,$p' | sed -n 3,6p | sed -E 's/^ +//' | tr '\n' '|')" = "2 - two|2 + TWO||6 + six|" ]
  panel_run '\x1b[C\x1b[C'
  rm -rf "$FAKE_CWD"
  printf '%s\n' "$plain" | grep -qE '^新\.md ［全体］ '
  printf '%s\n' "$plain" | grep -qE '^ +1 \+ 新しい$'
  printf '%s\n' "$plain" | grep -qE '^▶ 新\.md'
}

@test "panel: 差分が無ければ「差分なし」、git の外では「git の外」" {
  FAKE_CWD="$(make_tmp_git_repo)"
  export FAKE_CWD
  panel_run
  rm -rf "$FAKE_CWD"
  printf '%s\n' "$plain" | grep -qxF "差分なし"
  export FAKE_CWD="$TEST_TMPDIR"
  panel_run
  printf '%s\n' "$plain" | grep -qxF "git の外"
}

py() {  # py <python expression over m> — runs against the script's functions
  python3 -I -c "
import sys, types
src = open(sys.argv[1], encoding='utf-8').read().replace('if __name__ == \"__main__\":', 'if False:')
m = types.ModuleType('hp'); exec(compile(src, 'hp', 'exec'), m.__dict__)
print($1)" "$CMD"
}

@test "parse_diff: 足した行は新しい側、消した行は古い側の行番号を付ける" {
  run py "m.parse_diff('diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -3,3 +3,4 @@\n a\n-b\n+B\n+C\n d\n\\\\ No newline at end of file\n')"
  [ "$output" = "[(' ', 3, 'a'), ('-', 4, 'b'), ('+', 4, 'B'), ('+', 5, 'C'), (' ', 6, 'd')]" ]
}

@test "body_rows: 日本語は 2 桁で数えて折り返し、続きは行番号の下を空ける" {
  run py "'\n'.join(r for r, _ in m.body_rows([('+', 7, '一二三四五六七')], True, 17)[0])"
  plain="$(printf '%s\n' "$output" | sed -E 's/\x1b\[[0-9;]*m//g')"
  # 17 columns: 4 for the number, 3 for the sign, 10 for the text.
  [ "$plain" = "   7 + 一二三四五
       六七" ]
}

@test "changed: commit の無いリポジトリ・バイナリ・消したファイルでも落ちない" {
  d="$(mktemp -d /private/tmp/dotfiles-test.XXXXXX)"
  git -C "$d" init -q -b main
  printf 'a\nb\n' > "$d/n.txt"
  printf 'a\0b' > "$d/z.bin"
  run py "[(f['path'], f['add'], f['new'], f['binary']) for f in sorted(m.changed('$d')[1], key=lambda f: f['path'])]"
  [ "$output" = "[('n.txt', 2, True, False), ('z.bin', 0, True, True)]" ]
  git -C "$d" add -A
  git -C "$d" -c user.email="test@example.com" -c user.name="test" commit -q -m one
  rm "$d/n.txt"
  run py "[(k, n, t) for f in m.changed('$d')[1] for k, n, t in m.file_lines(m.changed('$d')[0], f)]"
  rm -rf "$d"
  [ "$output" = "[('-', 1, 'a'), ('-', 2, 'b')]" ]
}

@test "safe / read_new: 制御文字は点にし、リンクは辿らず、大きすぎる・普通でないファイルは読まない" {
  run py "[m.safe('a\x1b[31mb‮c\td'), m.wrap('x\x07y', 10)]"
  [ "$output" = "['a·[31mb·c    d', ['x·y']]" ]
  ln -s /etc/hosts "$TEST_TMPDIR/link"
  mkfifo "$TEST_TMPDIR/pipe"
  head -c 2000001 /dev/zero | tr '\0' 'a' > "$TEST_TMPDIR/big"
  run py "[m.read_new('$TEST_TMPDIR/link'), m.read_new('$TEST_TMPDIR/pipe'), m.read_new('$TEST_TMPDIR/big')]"
  [ "$output" = "[(['-> /etc/hosts'], False), ([], True), (None, False)]" ]
}

@test "panel: ↑↓ で 1 行ずつ、Cmd+Opt+↑↓（Page Up / Down で届く）で大きく動かす" {
  FAKE_CWD="$(make_tmp_git_repo)"
  export FAKE_CWD
  seq 1 60 > "$FAKE_CWD/n.txt"
  panel_run '\x1b[B\x1b[B\x1b[A'
  # Two down, one up: the first row shown is line 2.
  [ "$(printf '%s\n' "$plain" | grep -E '^ +[0-9]+ \+' | head -1 | sed -E 's/ +/ /g')" = " 2 + 2" ]
  # One Page Down from the top goes further than a line.
  panel_run '\x1b[6~'
  rm -rf "$FAKE_CWD"
  first="$(printf '%s\n' "$plain" | grep -E '^ +[0-9]+ \+' | head -1 | sed -E 's/^ +([0-9]+).*/\1/')"
  [ "$first" -ge 8 ]
}

@test "focus: Claude のペインからは右のペインへ、右のペインからは戻す。右のペインが無ければ何もしない" {
  panes "$(pane w1:p2 '' claude)" "$(pane w1:p9 progress)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" focus
  [ "$status" -eq 0 ]
  HERDR_ACTIVE_PANE_ID=w1:p9 run "$CMD" focus
  [ "$(grep '^pane focus' "$TEST_TMPDIR/calls" | tr '\n' '|')" = "pane focus --direction right --pane w1:p2|pane focus --direction left --pane w1:p9|" ]
  rm "$TEST_TMPDIR/calls"
  panes "$(pane w1:p2 '' claude)"
  HERDR_ACTIVE_PANE_ID=w1:p2 run "$CMD" focus
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pane focus' "$TEST_TMPDIR/calls")" -eq 0 ]
}
