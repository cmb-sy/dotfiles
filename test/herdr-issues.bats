#!/usr/bin/env bats
# herdr のタブをリポジトリごとの見出しの下に 1 件 1 行で一覧する。herdr と gh のスタブと偽の会話ログで、--once の出力と、端末でのクリックを検査する。

load "helpers/common"
bats_require_minimum_version 1.5.0

# 2026-03-01 12:00:00 UTC. Ages are counted back from here.
NOW=1772366400
DAY=86400

setup() {
  make_tmpdir
  cat > "$TEST_TMPDIR/herdr" <<EOF
#!/bin/bash
case "\$1 \$2" in
  "workspace list") printf '%s' "\${FAKE_WS:-}"; exit "\${FAKE_HERDR_EXIT:-0}" ;;
  "tab list")
    # A file holding seconds makes herdr slow from then on.
    [ -n "\${FAKE_SLOW_FILE:-}" ] && [ -s "\$FAKE_SLOW_FILE" ] && sleep "\$(cat "\$FAKE_SLOW_FILE")"
    # A file lets a test change the tabs while the board runs.
    if [ -n "\${FAKE_TABS_FILE:-}" ]; then cat "\$FAKE_TABS_FILE"; else printf '%s' "\${FAKE_TABS:-}"; fi
    exit "\${FAKE_HERDR_EXIT:-0}" ;;
  "agent list") printf '%s' "\${FAKE_AGENTS:-}"; exit "\${FAKE_HERDR_EXIT:-0}" ;;
  "workspace create") printf "%s\\n" "\$*" >> "$TEST_TMPDIR/calls"; printf '%s' "\${FAKE_CREATE:-}"; exit 0 ;;
  "pane list") printf '%s' "\${FAKE_PANES:-}"; exit 0 ;;
  "pane process-info") printf '%s' "\${FAKE_PROC:-}"; exit 0 ;;
  "pane layout") printf '%s' "\${FAKE_LAYOUT:-}"; exit 0 ;;
  "pane get")
    if [ "\$3" = "\${FAKE_PANE_ID:-}" ]; then printf '%s' "\${FAKE_PANE:-}"; fi
    exit 0 ;;
  "pane read")
    # FAKE_READ: a directory with one file per pane id, the screen herdr shows
    # for that pane; a pane without one is unknown. Text mode drops the colours.
    f="\${FAKE_READ:-}/\$3"
    if [ -z "\${FAKE_READ:-}" ] || [ ! -f "\$f" ]; then
      printf '{"code":"pane_not_found","message":"pane %s not found"}\\n' "\$3"
      exit 1
    fi
    case " \$* " in
      *" --format ansi "*) cat "\$f" ;;
      *) perl -pe 's/\\e\\[[0-9;]*m//g' "\$f" ;;
    esac
    exit 0 ;;
  "agent focus") printf "%s\\n" "\$*" >> "$TEST_TMPDIR/calls"; exit "\${FAKE_AGENT_FOCUS_EXIT:-0}" ;;
esac
printf "%s\\n" "\$*" >> "$TEST_TMPDIR/calls"
EOF
  cat > "$TEST_TMPDIR/gh" <<EOF
#!/bin/bash
printf "%s\\n" "\$*" >> "$TEST_TMPDIR/gh-calls"
[ -n "\${FAKE_GH_SLEEP:-}" ] && sleep "\$FAKE_GH_SLEEP"
n="" repo=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    --repo) repo="\$2"; shift ;;
    [0-9]*) n="\$1" ;;
  esac
  shift
done
case " \${FAKE_GH_FAIL:-} " in *" \$n "*) echo "gh: no issue \$n" >&2; exit 1 ;; esac
printf '{"title":"%s の題 %s"}\\n' "\$repo" "\$n"
EOF
  # osascript: records its script; never reaches the real Ghostty.
  cat > "$TEST_TMPDIR/osascript" <<EOF
#!/bin/bash
# "osascript - <zoom> <native>": the script on stdin, its arguments after.
if [ "\$1" = - ]; then
  printf 'args: %s %s\n%s\n---\n' "\$2" "\$3" "\$(cat)" >> "$TEST_TMPDIR/osa-calls"
  if [ "\$2" = yes ] && [ "\${FAKE_OSA_ZOOM:-}" = absent ]; then echo absent; else echo done; fi
  exit "\${FAKE_OSA_EXIT:-0}"
fi
printf '%s\n---\n' "\$2" >> "$TEST_TMPDIR/osa-calls"
# FAKE_OSA_CLOSED: how many sidebar splits the close script found.
# An open clears first and stops there when it found the split it just made.
case "\$2" in
  *"toggle_split_zoom"*) echo "\${FAKE_OSA_ZOOM:-zoomed}" ;;
  *"return id of s"*)
    case "\${FAKE_OSA_CLOSED:-0}:\$2" in
      0:*) echo "\${FAKE_OSA_ID:-DEAD-0000}" ;;
      *'if n > 0 then return "closed"'*) echo closed ;;
      *) echo "\${FAKE_OSA_SPLIT:-\${FAKE_OSA_ID:-DEAD-0000}}" ;;
    esac ;;
  *"close term"*) echo "\${FAKE_OSA_CLOSED:-0}" ;;
esac
exit "\${FAKE_OSA_EXIT:-0}"
EOF
  chmod +x "$TEST_TMPDIR/herdr" "$TEST_TMPDIR/gh" "$TEST_TMPDIR/osascript"
  export OSASCRIPT_BIN="$TEST_TMPDIR/osascript"
  export HERDR_BIN="$TEST_TMPDIR/herdr"
  export GH_BIN="$TEST_TMPDIR/gh"
  export HERDR_ISSUES_ROOTS="$TEST_TMPDIR/acct"
  export HERDR_ISSUES_CACHE="$TEST_TMPDIR/cache"
  export HERDR_ISSUES_NOW="$NOW"
  export HERDR_ISSUES_REPOS="$TEST_TMPDIR/repos"
  export HERDR_ISSUES_GROUPS="$TEST_TMPDIR/groups"
  export HERDR_ISSUES_AI=0 HERDR_ISSUES_SESSION=0
  export HERDR_ISSUES_LABELS="$TEST_TMPDIR/labels"
  export HERDR_ISSUES_SUMMARY="$TEST_TMPDIR/summary"
  export HERDR_ISSUES_SOCKET="$TEST_TMPDIR/no-socket"
  # Panes' screens (see screen); a pane without one cannot be read.
  export FAKE_READ="$TEST_TMPDIR/screens"
  # The dxp sync's state file (see dxp_status); absent unless a test writes it.
  export HERDR_ISSUES_STATUS_FILE="$TEST_TMPDIR/dxp-status.json"
  # The user's markers (herdr-mark), never the real set. 🌲 has no meaning.
  export HERDR_MARKS_FILE="$TEST_TMPDIR/marks.tsv"
  printf '%s\t%s\n' '📤' '返事待ち' '✅' '自分の分は完了・クローズ待ち' '🔥' '進行中' '🟢' 'general' '🌲' '' > "$HERDR_MARKS_FILE"
  # Relative dates count calendar days in local time; pin the zone.
  export TZ=UTC
  # Run inside herdr, these would hide whichever tab ran the tests.
  unset HERDR_PANE_ID HERDR_ISSUES_SELF
  # --once cuts lines at 160 columns; a test sets COLUMNS when it wants another width.
  unset COLUMNS
  CMD="$BATS_TEST_DIRNAME/../bin/herdr-issues"
}

teardown() { rm -rf "$TEST_TMPDIR"; }

# ws <workspace_id> <label>
ws() { printf '{"workspace_id":"%s","label":"%s","pane_count":1,"focused":false}' "$1" "$2"; }

# tab <tab_id> <label>: the workspace is the part of the id before ":".
tab() {
  printf '{"tab_id":"%s","workspace_id":"%s","label":"%s","focused":false,"agent_status":"idle","pane_count":1}' \
    "$1" "${1%%:*}" "$2"
}

# ag <tab_id> <agent_status> <session_id> [cwd]
ag() {
  printf '{"agent_session":{"value":"%s"},"agent_status":"%s","cwd":"%s","tab_id":"%s","workspace_id":"%s","pane_id":"%s"}' \
    "$3" "$2" "${4:-$TEST_TMPDIR}" "$1" "${1%%:*}" "${1%%:*}:p$3"
}

# state <workspaces> <tabs> <agents>: comma-joined objects from ws / tab / ag.
state() {
  export FAKE_WS="{\"result\":{\"workspaces\":[$1]}}"
  export FAKE_TABS="{\"result\":{\"tabs\":[$2]}}"
  export FAKE_AGENTS="{\"result\":{\"agents\":[$3]}}"
}

# repo <dir> <owner/name>: a work tree under $TEST_TMPDIR whose origin is that repo.
repo() {
  git init -q "$TEST_TMPDIR/$1"
  git -C "$TEST_TMPDIR/$1" remote add origin "https://github.com/$2.git"
}

iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%S.000Z; }
stamp() { date -r "$1" +%Y%m%d%H%M.%S; }

# u <hex>: a JSON \u escape, built at run time so no raw control character sits in this file.
u() { printf '\\u%s' "$1"; }

# screen <pane_id> <text>: what herdr pane read shows for that pane. ag names
# the pane of session sN in workspace wM "wM:psN".
screen() { mkdir -p "$FAKE_READ"; printf '%s\n' "$2" > "$FAKE_READ/$1"; }

# box <input>: the bottom of a Claude Code pane, its input box holding <input>
# (escapes allowed): a rule, "❯" and a no-break space, the input, a rule.
box() {
  local rule
  rule="$(printf '─%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
  printf '%s\n' '⏺ 前の返答の最後の行' '' "$rule" "❯$(printf '\302\240')$1" "$rule" '  status line'
}

# warning: the emoji Claude puts in a heading that asks the user to decide (U+26A0 U+FE0F).
warning() { printf '\342\232\240\357\270\217'; }

# faint <text>: <text> drawn faint (SGR 2), as Claude Code draws a suggestion.
faint() { printf '\033[0m\033[2m%s\033[0m' "$1"; }

# dxp_repo: the workspace "dxp" is acme/dxp, as with the user's checkout,
# which has no origin remote.
dxp_repo() { printf '%s\n' 'dxp  acme/dxp' > "$HERDR_ISSUES_REPOS"; }

# dxp_status <written_at> <entries>: the dxp sync's state file, its issues
# object holding <entries> ('"2214": {"label": "相手待ち", "detail": "…"}, …').
dxp_status() {
  printf '{"written_at": %s, "issues": {%s}}\n' "$1" "$2" > "$HERDR_ISSUES_STATUS_FILE"
}

# tx <session_id>: that session's transcript.
tx() { printf '%s' "$TEST_TMPDIR/acct/projects/p/$1.jsonl"; }

# log_at <session_id> <age_seconds>: append a line that makes the session that old.
log_at() {
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]},"timestamp":"%s"}\n' \
    "$(iso $((NOW - $2)))" >> "$(tx "$1")"
}

# say <session_id> <content as JSON>: a user line.
say() {
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  printf '{"type":"user","message":{"role":"user","content":%s},"timestamp":"%s"}\n' \
    "$2" "$(iso $((NOW - DAY)))" >> "$(tx "$1")"
}

# reply <session_id> <text> [JSON object merged into the line]: an assistant line with that text.
reply() {
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  python3 -I -c '
import json, sys
line = {"type": "assistant", "timestamp": sys.argv[2],
        "message": {"role": "assistant", "content": [{"type": "text", "text": sys.argv[1]}]}}
if sys.argv[3]:
    line.update(json.loads(sys.argv[3]))
print(json.dumps(line, ensure_ascii=False))' "$2" "$(iso $((NOW - DAY)))" "${3:-}" >> "$(tx "$1")"
}

# cells: the output with each run of 2+ spaces as "|". A row reads
# "|<issue>|<marker and meaning>|<time>|<summary>"; a row without a marker
# reads "|<issue>|<time>|<summary>".
# The agent state and the tag (【作業中】…) are left out; their own tests read them with states.
cells() {
  printf '%s\n' "$output" | sed -E 's/  +/|/g' \
    | sed -E 's/\|【(作業中|あなた待ち|サブエージェント待ち|相手待ち|未着手|済み|指示待ち)】[^|]*//'
}
states() { printf '%s\n' "$output" | sed -E 's/  +/|/g'; }

# tty_once: --once in a 24x160 pty, so the colours show; prints the raw output.
tty_once() {
  python3 -c '
import fcntl, os, pty, struct, sys, termios
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 160, 0, 0))
    os.execv(sys.argv[1], [sys.argv[1], "--once"])
out = b""
while True:
    try:
        chunk = os.read(fd, 65536)
    except OSError:
        break
    if not chunk:
        break
    out += chunk
os.waitpid(pid, 0)
sys.stdout.write(out.decode())' "$CMD"
}

# rows / heads: the row lines (indented under their heading) and the
# repository headings, in order.
rows() { printf '%s\n' "$output" | grep -E '^  [^ ]'; }
heads() { printf '%s\n' "$output" | grep -vE '^$|^ |^放置'; }

# order <ERE>: the matches in the output, in reading order, space-separated.
order() { printf '%s\n' "$output" | grep -oE "$1" | tr '\n' ' '; }

# board <rows> <cols> <action>...: run the live board in a pty of that size.
# Actions: wait:<text> / gone:<text> (until the screen shows / stops showing it),
# cursor:<text> (until the reverse-video row shows it, within 3 s), has:<bytes>
# (until the raw output holds them), click:<text> (left click on that text),
# key:<chars>, exec:<command, no shell>. In has: and key:, \e is ESC and \r is Enter.
# Prints status=, restored= (mouse off and cursor back), frame_rows=, missed= for
# each wait that timed out or click that found nothing, then the last frame.
board() {
  python3 - "$CMD" "$@" <<'PY'
import fcntl, os, pty, re, select, shlex, struct, subprocess, sys, termios, time, unicodedata

cmd, rows, cols, actions = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4:]
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, int(os.environ.get("BOARD_XPIXEL", "0")), 0))
    os.execv(cmd, [cmd] + shlex.split(os.environ.get("BOARD_ARGS", "")))

out = bytearray()
missed = []


def pump(seconds):
    end = time.time() + seconds
    while time.time() < end:
        ready, _, _ = select.select([fd], [], [], max(0, end - time.time()))
        if not ready:
            continue
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            return
        if not chunk:
            return
        out.extend(chunk)


def send(data):
    # The board may already be gone; that shows in status=, not as a crash here.
    try:
        os.write(fd, data)
    except OSError:
        pass


ESCAPES = r"\x1b\[[0-9;?<]*[A-Za-z]"
# An SGR sequence that turns on reverse video (parameter 7).
REVERSE = re.compile(r"\x1b\[(?:[0-9]*;)*7(?:;[0-9]*)*m")


def raw_frame():
    # The last drawn screen, line by line, escapes kept.
    text = out.decode("utf-8", "replace")
    home = text.rfind("\x1b[H")
    return (text[home + 3:] if home >= 0 else text).split("\r\n")


def frame():
    return [re.sub(ESCAPES, "", line) for line in raw_frame()]


def cursor_row():
    return next((re.sub(ESCAPES, "", line) for line in raw_frame() if REVERSE.search(line)), "")


def keys(arg):
    return arg.replace("\\e", "\x1b").replace("\\r", "\r").encode()


def width(s):
    return sum(0 if unicodedata.combining(c) else
               2 if unicodedata.east_asian_width(c) in ("W", "F") else 1 for c in s)


def until(test, seconds):
    end = time.time() + seconds
    while time.time() < end and not test():
        pump(0.1)
    return test()


for action in actions:
    kind, _, arg = action.partition(":")
    if kind == "wait":
        if not until(lambda: any(arg in line for line in frame()), 10):
            missed.append(action)
        pump(0.3)
    elif kind == "gone":
        if not until(lambda: not any(arg in line for line in frame()), 10):
            missed.append(action)
    elif kind == "cursor":
        # Shorter than the 5 s redraw: a key must show at once.
        if not until(lambda: arg in cursor_row(), 3):
            missed.append(action)
    elif kind == "has":
        if not until(lambda: keys(arg) in out, 10):
            missed.append(action)
    elif kind == "exec":
        subprocess.run(shlex.split(arg))
    elif kind == "click":
        hit = next(((i, line) for i, line in enumerate(frame()) if arg in line), None)
        if hit is None:
            missed.append(action)
            continue
        y, x = hit[0] + 1, width(hit[1][:hit[1].index(arg)]) + 1
        send(b"\x1b[<0;%d;%dM\x1b[<0;%d;%dm" % (x, y, x, y))
        pump(1.0)
    elif kind == "key":
        send(keys(arg))
        pump(0.3)

status = None
end = time.time() + 5
while time.time() < end:
    done, raw = os.waitpid(pid, os.WNOHANG)
    if done:
        status = os.waitstatus_to_exitcode(raw)
        break
    pump(0.1)
if status is None:
    os.kill(pid, 9)
    os.waitpid(pid, 0)
on, off = out.rfind(b"\x1b[?1000h"), out.rfind(b"\x1b[?1000l")
print("status=%s" % status)
print("restored=%d" % (0 <= on < off and b"\x1b[?25h" in out[off:]))
print("frame_rows=%d" % len(frame()))
for action in missed:
    print("missed=" + action)
print("\n".join(frame()))
PY
}

# no_missed: every wait and click of the last board run found its text.
no_missed() { [ "$(printf '%s\n' "$output" | grep -c '^missed=')" -eq 0 ]; }

@test "印の列は g で付けた 🟢 だけを出し、ほかの絵文字は出さない" {
  repo ra o/a
  state "$(ws w1 🤖app)" \
    "$(tab w1:t1 '📤#12 ログイン修正'),$(tab w1:t2 '🟢alpha'),$(tab w1:t3 beta),$(tab w1:t4 '🔵gamma'),$(tab w1:t5 'delta 🔥')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4),$(ag w1:t5 idle s5)"
  for i in 1 2 3 4 5; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
  cells | grep -qxF "|alpha|🟢|2分前"
  # No marker from the set leads these labels, so the state stays blank.
  cells | grep -qxF "|beta|3分前"
  cells | grep -qxF "|gamma|4分前"
  cells | grep -qxF "|delta|5分前"
}

@test "タブ名の後ろの 🟢 も印に出し、ほかの絵文字は出さない" {
  state "$(ws w1 dxp)" "$(tab w1:t1 '2413 🥇 📤'),$(tab w1:t2 '2410 🟢'),$(tab w1:t3 '2497 🥉 ✅')" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  for i in 1 2 3; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#2413|1分前"
  cells | grep -qxF "|#2410|🟢|2分前"
  cells | grep -qxF "|#2497|3分前"
}

@test "印の列は 🟢 の幅でそろえ、印の無い行は空ける" {
  state "$(ws w1 dxp)" "$(tab w1:t1 '2413 🟢'),$(tab w1:t2 '2410 ✅')" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF "  #2413  🟢  【指示待ち】  1分前"
  printf '%s\n' "$output" | grep -qxF "  #2410      【指示待ち】  2分前"
}

@test "ラベルの見出しを登録した順に出し、ラベルの無い行はその他が無ければ末尾のラベルなしに入れる" {
  printf '%s\n' 'L2' 'L1' 'none' > "$HERDR_ISSUES_LABELS"
  printf '%s\t%s\n' a L1 b L2 > "$HERDR_ISSUES_GROUPS"
  state "$(ws w1 app),$(ws w2 lib),$(ws w3 new1),$(ws w4 new2)" \
    "$(tab w1:t1 a),$(tab w2:t1 b),$(tab w3:t1 c),$(tab w4:t1 d)" \
    "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2),$(ag w3:t1 idle s3),$(ag w4:t1 idle s4)"
  log_at s1 60
  log_at s2 600
  log_at s3 300
  log_at s4 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -vE '^ |^$' | tr '\n' ' ')" = "L2 L1 ラベルなし " ]
}

@test "どのタブにも印が無ければ印の列を詰める" {
  state "$(ws w1 🟢app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF "  alpha  【指示待ち】  1分前"
}

@test "🟢 以外の印はタブ名の先頭にあっても出さない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '🌲alpha')" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|alpha|1分前"
}

@test "印の一覧が無くても一覧を出し、状態は空にする" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '📤alpha')" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run env HERDR_MARKS_FILE="$TEST_TMPDIR/missing.tsv" "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|alpha|1分前"
}

@test "印の列には herdr の状態や返答の札を出さず、herdr の状態はどの列にも出さない" {
  repo ra o/a
  printf 'dots title\n' > "$HERDR_ISSUES_SUMMARY"
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '#21 決めてほしい'),$(tab w1:t2 '#22 落ちた'),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 working s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 blocked s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 done s3)"
  reply s1 '## 【要判断】 [a] 決めてほしい'
  reply s2 '## 【失敗】 [b] 落ちた'
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#21|【作業中】|1分前|決めてほしい — o/a の題 21"
  states | grep -qxF "|#22|【あなた待ち】|2分前|許可待ち|落ちた — o/a の題 22"
  states | grep -qxF "|gamma|【指示待ち】|3分前"
  # The tag column has its own words (【作業中】); the other columns have none of these.
  [ "$(cells | grep -cE 'あなたの番|要対応|作業中|完了|回答済み|待機|片付け候補|未読|▶|●|✓')" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -cE 'working|blocked|done|idle')" -eq 0 ]
}

@test "同じ issue のタブは 1 件にまとめて【作業中】を優先し、知らない herdr の状態も出さない" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '#5 a'),$(tab w1:t2 '#5 b'),$(tab w1:t3 other)" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 sleeping s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|#5 (2タブ)|【作業中】|"
  states | grep -q "^|other|【指示待ち】|"
  [ "$(printf '%s\n' "$output" | grep -cE 'working|idle|sleeping')" -eq 0 ]
}

@test "端末では今日の時刻を緑にし、herdr の状態は出さない" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha),$(tab w1:t2 🟢beta)" "$(ag w1:t1 working s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 $((3 * DAY))
  run tty_once
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | grep -cE 'working|idle')" -eq 0 ]
  printf '%s' "$output" | grep -qF $'\e[1;32m1分前'
  printf '%s' "$output" | grep -qF $'\e[1m3日前'
}

@test "右端に札を出し、working のエージェントがいれば【作業中】、手がかりが無ければ【指示待ち】にする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正'),$(tab w1:t2 '#13 画面調整'),$(tab w1:t3 '#13 画面調整の続き')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 working s3 "$TEST_TMPDIR/ra")"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#12|【指示待ち】|1分前|ログイン修正 — o/a の題 12"
  # One working agent among the row's tabs is enough.
  states | grep -qxF "|#13 (2タブ)|【作業中】|2分前|画面調整 — o/a の題 13"
}

@test "端末では札に色を付け、【作業中】は緑の太字・【指示待ち】は灰色にする" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta)" "$(ag w1:t1 working s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  run tty_once
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF $'\e[1;32m【作業中】'
  printf '%s' "$output" | grep -qF $'\e[90m【指示待ち】'
}

@test "idle のペインの入力欄に未送信の文字があれば【あなた待ち】と、その文字を 30 桁まで赤で出す" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正'),$(tab w1:t2 '#13 画面調整')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  screen w1:ps1 "$(box 'PR を見てから直して')"
  screen w1:ps2 "$(box 'とても長い依頼文がここに入っていて三十桁を超えてしまう')"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#12|【あなた待ち】|1分前|「PR を見てから直して」|ログイン修正 — o/a の題 12"
  states | grep -qxF "|#13|【あなた待ち】|2分前|「とても長い依頼文がここに入っ…」|画面調整 — o/a の題 13"
  run tty_once
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF $'\e[1;31m【あなた待ち】'
  printf '%s' "$output" | grep -qF $'\e[1;31m「PR を見てから直して」\e[0m'
}

@test "入力欄が空か空白だけなら【あなた待ち】にしない" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  screen w1:ps1 "$(box '')"
  screen w1:ps2 "$(box "   $(printf '\302\240') ")"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|alpha|【指示待ち】|1分前"
  states | grep -qxF "|beta|【指示待ち】|2分前"
}

@test "入力欄の薄い字は Claude の候補なので入力に数えず、色が付いただけの字は数える" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  screen w1:ps1 "$(box "$(faint 'Try "fix lint errors"')")"
  screen w1:ps2 "$(box "書きかけ$(faint 'の続きの候補')")"
  # 38;2;r;g;b picks a colour; that 2 is not faint.
  screen w1:ps3 "$(box "$(printf '\033[0m\033[38;2;153;153;153m%s\033[0m' '色付きの入力')")"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|alpha|【指示待ち】|1分前"
  states | grep -qxF "|beta|【あなた待ち】|2分前|「書きかけ」"
  states | grep -qxF "|gamma|【あなた待ち】|3分前|「色付きの入力」"
}

@test "罫線の直下に無い ❯ の行は入力欄と見ず、画面に残った過去の依頼を【あなた待ち】にしない" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  # A menu covers the input box; the request sent before is still on the screen.
  screen w1:ps1 "$(printf '%s\n' '⏺ 前の返答' "❯$(printf '\302\240')前に送った依頼" '⏺ 返答' '  1. はい' '  2. いいえ')"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|alpha|【指示待ち】|1分前"
}

@test "ペインを読めなければ【あなた待ち】にせず、ほかの行はそのまま出す" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  # No screen for w1:ps1: herdr cannot read that pane.
  screen w1:ps2 "$(box '送る前の文')"
  log_at s1 60
  log_at s2 120
  run --separate-stderr "$CMD" --once
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  states | grep -qxF "|alpha|【指示待ち】|1分前"
  states | grep -qxF "|beta|【あなた待ち】|2分前|「送る前の文」"
}

@test "working のエージェントがいる行は、ほかのペインの入力欄に文字があっても【作業中】にする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 前半'),$(tab w1:t2 '#12 後半')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra")"
  screen w1:ps1 "$(box '送る前の文')"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#12 (2タブ)|【作業中】|1分前|前半 — o/a の題 12"
}

@test "acme/dxp の行は状態ファイルの札と中身を出し、札ごとに色を分ける" {
  dxp_repo
  dxp_status "$NOW" '"2214": {"label": "相手待ち", "detail": "PR #2543 のレビュー"},
    "2215": {"label": "未着手", "detail": "#2214 が先"}, "2216": {"label": "未着手"},
    "2217": {"label": "済み", "detail": ""}, "2218": {"label": "作業中", "detail": "画面の文言を直す"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2214),$(tab w1:t2 2215),$(tab w1:t3 2216),$(tab w1:t4 2217),$(tab w1:t5 2218)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4),$(ag w1:t5 idle s5)"
  for i in 1 2 3 4 5; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#2214|【相手待ち】|1分前|PR #2543 のレビュー|acme/dxp の題 2214"
  states | grep -qxF "|#2215|【未着手】|2分前|#2214 が先|acme/dxp の題 2215"
  states | grep -qxF "|#2216|【未着手】|3分前|acme/dxp の題 2216"
  states | grep -qxF "|#2217|【済み】|4分前|acme/dxp の題 2217"
  # 作業中 for the sync with its Claude idle is the user's move.
  states | grep -qxF "|#2218|【あなた待ち】|5分前|画面の文言を直す|acme/dxp の題 2218"
  run tty_once
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF $'\e[33m【相手待ち】'
  printf '%s' "$output" | grep -qF $'\e[33mPR #2543 のレビュー\e[0m'
  printf '%s' "$output" | grep -qF $'\e[90m#2214 が先\e[0m'
  printf '%s' "$output" | grep -qF $'\e[90m【未着手】'
  printf '%s' "$output" | grep -qF $'\e[90m【済み】'
  printf '%s' "$output" | grep -qF $'\e[1;31m【あなた待ち】'
  printf '%s' "$output" | grep -qF $'\e[1;31m画面の文言を直す\e[0m'
}

@test "状態ファイルは acme/dxp の行だけに使い、【作業中】と【あなた待ち】のほうを先にする" {
  dxp_repo
  repo ra o/a
  dxp_status "$NOW" '"2214": {"label": "相手待ち", "detail": "PR のレビュー"},
    "2215": {"label": "未着手"}, "12": {"label": "済み"}'
  state "$(ws w1 dxp),$(ws w2 app)" "$(tab w1:t1 2214),$(tab w1:t2 2215),$(tab w2:t1 '#12 ログイン修正')" \
    "$(ag w1:t1 working s1),$(ag w1:t2 idle s2),$(ag w2:t1 idle s3 "$TEST_TMPDIR/ra")"
  screen w1:ps2 "$(box '続きをお願い')"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#2214|【作業中】|1分前|acme/dxp の題 2214"
  states | grep -qxF "|#2215|【あなた待ち】|2分前|「続きをお願い」|acme/dxp の題 2215"
  # Another repository's #12 is not dxp's issue 12.
  states | grep -qxF "|#12|【指示待ち】|3分前|ログイン修正 — o/a の題 12"
}

@test "同期が作業中とした課題でも、タブの Claude が誰も working でなければ【あなた待ち】と同期のやることを出す" {
  dxp_repo
  dxp_status "$NOW" '"2214": {"label": "作業中", "detail": "stg の確認結果を issue にコメントする"},
    "2215": {"label": "作業中", "detail": "API を直す"}, "2216": {"label": "作業中", "detail": "画面を直す"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2214),$(tab w1:t2 2215),$(tab w1:t3 2216)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 working s2),$(ag w1:t3 done s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  # What to do is cut at its column's 24 columns.
  states | grep -qxF "|#2214|【あなた待ち】|1分前|stg の確認結果を issue …|acme/dxp の題 2214"
  states | grep -qxF "|#2215|【作業中】|2分前|acme/dxp の題 2215"
  states | grep -qxF "|#2216|【あなた待ち】|3分前|画面を直す|acme/dxp の題 2216"
}

@test "状態ファイルが 1 時間より古ければ、dxp の見出しに（同期 n 時間前）を添える" {
  dxp_repo
  state "$(ws w1 dxp)" "$(tab w1:t1 2214),$(tab w1:t2 2216)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  entries='"2214": {"label": "相手待ち", "detail": "PR のレビュー"}, "2216": {"label": "未着手"}'
  dxp_status $((NOW - 3600)) "$entries"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#2214|【相手待ち】|1分前|PR のレビュー|acme/dxp の題 2214"
  [ "$(heads)" = "dxp" ]
  dxp_status $((NOW - 3601)) "$entries"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(heads)" = "dxp  （同期 1 時間前）" ]
  states | grep -qxF "|#2214|【相手待ち】|1分前|PR のレビュー|acme/dxp の題 2214"
  states | grep -qxF "|#2216|【未着手】|2分前|acme/dxp の題 2216"
  dxp_status $((NOW - 3 * 3600 - 3599)) "$entries"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(heads)" = "dxp  （同期 3 時間前）" ]
}

@test "状態ファイルが無い・読めない・壊れている・形が違えば、黙って【指示待ち】にする" {
  dxp_repo
  state "$(ws w1 dxp)" "$(tab w1:t1 2214)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  good='{"label": "相手待ち", "detail": "PR のレビュー"}'
  for body in '' 'not json' "$(printf '\377\376')" '[]' "{\"written_at\": $NOW}" \
      "{\"written_at\": \"$NOW\", \"issues\": {\"2214\": $good}}" \
      "{\"written_at\": true, \"issues\": {\"2214\": $good}}" \
      "{\"written_at\": NaN, \"issues\": {\"2214\": $good}}" \
      "{\"written_at\": -Infinity, \"issues\": {\"2214\": $good}}" \
      "{\"written_at\": $NOW, \"issues\": [$good]}" \
      "{\"written_at\": $NOW, \"issues\": {\"2214\": \"相手待ち\"}}" \
      "{\"written_at\": $NOW, \"issues\": {\"2214\": {\"label\": \"保留\"}}}" \
      "{\"written_at\": $NOW, \"issues\": {\"2214\": {\"label\": [\"相手待ち\"]}}}" \
      "{\"written_at\": $NOW, \"issues\": {\"2214\": {\"label\": \"相手待ち\", \"detail\": 5}}}"; do
    printf '%s' "$body" > "$HERDR_ISSUES_STATUS_FILE"
    run --separate-stderr "$CMD" --once
    echo "body=$body"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    states | grep -qxF "|#2214|【指示待ち】|1分前|acme/dxp の題 2214"
  done
  rm -f "$HERDR_ISSUES_STATUS_FILE"
  run --separate-stderr "$CMD" --once
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  states | grep -qxF "|#2214|【指示待ち】|1分前|acme/dxp の題 2214"
  # A directory where the file should be cannot be read.
  mkdir "$HERDR_ISSUES_STATUS_FILE"
  run --separate-stderr "$CMD" --once
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  states | grep -qxF "|#2214|【指示待ち】|1分前|acme/dxp の題 2214"
}

@test "dxp の節は あなた待ち・作業中・相手待ち・未着手・指示待ち・済み の順に並べ、同じ札の中と節の位置は今までどおり" {
  dxp_repo
  dxp_status "$NOW" '"2201": {"label": "済み"}, "2202": {"label": "未着手"}, "2203": {"label": "相手待ち"},
    "2204": {"label": "相手待ち"}, "2205": {"label": "未着手"}'
  state "$(ws w1 dxp),$(ws w2 lib)" \
    "$(tab w1:t1 2201),$(tab w1:t2 2202),$(tab w1:t3 2203),$(tab w1:t4 2204),$(tab w1:t5 2205),$(tab w1:t6 2206),$(tab w1:t7 2207),$(tab w1:t8 2208),$(tab w2:t1 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4),$(ag w1:t5 idle s5),$(ag w1:t6 idle s6),$(ag w1:t7 working s7),$(ag w1:t8 idle s8),$(ag w2:t1 idle s9)"
  screen w1:ps8 "$(box '続きをお願い')"
  # Newest first, 2201 to 2208; lib's only row is between 2202 and 2203.
  for i in 1 2 3 4 5 6 7 8; do log_at "s$i" $((i * 60)); done
  log_at s9 150
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order '#22[0-9]+')" = "#2208 #2207 #2203 #2204 #2202 #2205 #2206 #2201 " ]
  # The section keeps its place by its newest row (2201), ahead of lib.
  [ "$(heads | tr '\n' ' ')" = "dxp lib " ]
}

@test "blocked のペインがあれば【あなた待ち】許可待ちにする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 a'),$(tab w1:t2 '#13 b')" \
    "$(ag w1:t1 blocked s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#12|【あなた待ち】|1分前|許可待ち|a — o/a の題 12"
  states | grep -qxF "|#13|【指示待ち】|2分前|b — o/a の題 13"
}

@test "idle のペインの最後の返答の見出しが ⚠️ か【要判断】なら【あなた待ち】判断の依頼にする" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma),$(tab w1:t4 delta)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4)"
  reply s1 "## $(warning) [2498] 方針を決めてほしい"
  reply s2 '## 【要判断】 [a] どちらにするか'
  # A newer heading settles the ask before it.
  reply s3 "## $(warning) [x] 決めてほしい"
  reply s3 '## ✅ [x] 決まったので直した'
  # Only a heading's own mark asks: a plain heading with the emoji below it does not.
  reply s4 "## 作業の報告

注意: $(warning) は見出しではない"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  log_at s4 240
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|alpha|【あなた待ち】|1分前|判断の依頼"
  states | grep -q "^|beta|【あなた待ち】|2分前|判断の依頼"
  states | grep -qxF "|gamma|【指示待ち】|3分前"
  states | grep -qxF "|delta|【指示待ち】|4分前"
}

@test "状態ファイルがあなた待ち（PR の変更依頼）なら、Claude の最後の見出しが【相手待ち】でもあなた待ちにする" {
  dxp_repo
  dxp_status "$((NOW - 600))" '"2424": {"label": "あなた待ち", "detail": "PR #2551 の変更依頼"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2424)" "$(ag w1:t1 idle s1)"
  reply s1 '## 【相手待ち】 レビューを待っている'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|#2424|【あなた待ち】|1分前|PR #2551 の変更依頼"
}

@test "idle のペインの最後の返答の見出しが【相手待ち】なら【相手待ち】にする" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 working s2),$(ag w1:t3 idle s3)"
  reply s1 '## 【相手待ち】 レビューを待っている'
  # A working Claude is busier than any heading.
  reply s2 '## 【相手待ち】 レビューを待っている'
  # A newer heading settles the wait before it.
  reply s3 '## 【相手待ち】 レビューを待っている'
  reply s3 '## 【完了】 マージした'
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|alpha|【相手待ち】|1分前"
  states | grep -q "^|beta|【作業中】|2分前"
  states | grep -q "^|gamma|【指示待ち】|3分前"
}

@test "idle のペインの最後の札が【サブエージェント待ち】なら【サブエージェント待ち】にする" {
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 working s2),$(ag w1:t3 idle s3)"
  reply s1 '`【サブエージェント待ち】`'
  reply s2 '`【サブエージェント待ち】`'
  reply s3 '`【サブエージェント待ち】`'
  reply s3 '`【完了】`'
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|alpha|【サブエージェント待ち】|1分前"
  states | grep -q "^|beta|【作業中】|2分前"
  states | grep -q "^|gamma|【指示待ち】|3分前"
}

@test "acme/dxp のタブは今日動いていなくても出し、ほかの節は今日の行だけのまま" {
  dxp_repo
  state "$(ws w1 dxp),$(ws w2 🤖app)" "$(tab w1:t1 2214),$(tab w1:t2 'dxp の調べもの'),$(tab w2:t1 alpha),$(tab w2:t2 beta)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w2:t1 idle s3),$(ag w2:t2 idle s4)"
  log_at s1 $((3 * DAY))
  log_at s2 $((5 * DAY))
  log_at s3 60
  log_at s4 $((2 * DAY))
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#2214|3日前|acme/dxp の題 2214"
  # A tab without an issue number in the dxp workspace is a dxp tab too.
  cells | grep -qxF "|dxp の調べもの|5日前"
  cells | grep -qxF "|alpha|1分前"
  [ "$(printf '%s\n' "$output" | grep -c 'beta')" -eq 0 ]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "放置 1 件" ]
}

@test "dxp 以外の節は札で並べ替えず、新しい順のままにする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#11 a'),$(tab w1:t2 '#12 b'),$(tab w1:t3 '#13 c')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s3 "$TEST_TMPDIR/ra")"
  screen w1:ps3 "$(box '送る前の文')"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q "^|#13|【あなた待ち】|3分前|"
  [ "$(order '#1[0-9]')" = "#11 #12 #13 " ]
}

@test "状態ファイルにあってもタブの無い課題は行にしない（一覧はタブの一覧）" {
  dxp_repo
  dxp_status "$NOW" '"2214": {"label": "相手待ち", "detail": "PR のレビュー", "title": "ログインの不具合"},
    "2501": {"label": "相手待ち", "detail": "#2214 が先", "title": "[ワンプラ総合試験][FE] 通知の文面を直す_a_12"},
    "2544": {"label": "未着手", "title": "#14178 【DXP】古い API を消す"}, "2545": {"label": "未着手"},
    "2497": {"label": "済み", "title": "帳票の文字化け"},
    "2541": {"label": "あなた待ち", "detail": "判断の依頼", "title": "【DXP】 並び順の確認"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2214)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(rows | sed -E 's/  +/|/g')" = '|#2214|【相手待ち】|1分前|PR のレビュー|ログインの不具合' ]
  # A title from the state file needs no gh lookup, and no tabless issue is looked up.
  [ ! -e "$TEST_TMPDIR/gh-calls" ]
}

@test "状態ファイルに知らない札（古い優先待ちなど）があっても落ちず、その課題は状態ファイルに無いものとして扱う" {
  # A label outside SYNC_TAGS is skipped: a tab on it falls back to 【指示待ち】
  # or what its Claude shows, and without a tab it has no row.
  dxp_repo
  dxp_status "$NOW" '"2541": {"label": "優先待ち", "detail": "#2214 が先"}, "2542": {"label": "優先待ち"},
    "2543": {"label": "優先待ち"}, "2214": {"label": "相手待ち"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2541),$(tab w1:t2 2542),$(tab w1:t4 2214)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t4 idle s4)"
  screen w1:ps2 "$(box '続きをお願い')"
  for i in 1 2 4; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#2541|【指示待ち】|1分前|acme/dxp の題 2541"
  states | grep -q "^|#2542|【あなた待ち】|2分前|「続きをお願い」|"
  ! printf '%s' "$output" | grep -qF '#2543'
  ! printf '%s' "$output" | grep -qF '優先待ち'
}

@test "dxp の行は番号・札・時刻・中身・PR・題の固定の列にし、題は状態ファイルの題を短くして残りの幅に出す" {
  dxp_repo
  dxp_status "$NOW" '"2413": {"label": "相手待ち", "detail": "PR #2543 のレビュー", "pr": "PR #2543【レビュー待ち】",
      "title": "[ワンプラ総合試験][FE/BE] 利用停止した利用者のログイン後に 403 になる_a_3"},
    "2501": {"label": "未着手", "detail": "とても長い中身がここに入っていて二十四桁を超える", "pr": "PR なし",
      "title": "#13881 【DXP】人事グループ権限の解除モーダル"}'
  state "$(ws w1 dxp),$(ws w2 🤖app)" "$(tab w1:t1 2413),$(tab w2:t1 alpha)" "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2)"
  reply s1 '## 【完了】 [x] Claude の返答の結論'
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' dxp \
    "$(printf '  #2413  【相手待ち】  1分前  PR #2543 のレビュー%7sPR #2543【レビュー待ち】  利用停止した利用者のログイン後に 403 になる' '')" \
    '' app '  alpha  【指示待ち】  2分前')" ]
  # The title fills what the screen leaves and is cut there.
  run env COLUMNS=100 "$CMD" --once
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF "$(printf '  #2413  【相手待ち】  1分前  PR #2543 のレビュー%7sPR #2543【レビュー待ち】  利用停止した利用…' '')"
  # A title from the state file needs no gh lookup, and Claude's reply is not shown beside it.
  [ ! -e "$TEST_TMPDIR/gh-calls" ]
}

@test "状態ファイルの handed_over にある番号の dxp の行は、タブがあってもなくても出さない" {
  dxp_repo
  repo ra o/a
  printf '{"written_at": %s, "handed_over": [2413, "2501", "x", true, 0],
    "issues": {"2214": {"label": "相手待ち"}, "2501": {"label": "未着手"}, "2544": {"label": "未着手"}}}' "$NOW" \
    > "$HERDR_ISSUES_STATUS_FILE"
  state "$(ws w1 dxp),$(ws w2 🤖app)" "$(tab w1:t1 2214),$(tab w1:t2 2413),$(tab w1:t3 2600),$(tab w2:t1 '#2413 別の課題')" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w2:t1 idle s4 "$TEST_TMPDIR/ra")"
  for i in 1 2 3 4; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order '#2[0-9]+')" = "#2214 #2600 #2413 " ]
  # A dxp tab the file knows nothing of stays as it was.
  states | grep -qxF "|#2600|【指示待ち】|3分前|acme/dxp の題 2600"
  # The other repository's #2413 is not dxp's.
  states | grep -qxF "|#2413|【指示待ち】|4分前|別の課題 — o/a の題 2413"
  # Nothing handed over is left to count as stale either.
  [ "$(printf '%s\n' "$output" | grep -c '放置')" -eq 0 ]
}

@test "状態ファイルの中身と入力欄の文字の制御文字は端末に流さない" {
  dxp_repo
  dxp_status "$NOW" "\"2214\": {\"label\": \"相手待ち\", \"detail\": \"赤$(u 001b)[31mい中身$(u 202e)\"}"
  state "$(ws w1 dxp)" "$(tab w1:t1 2214),$(tab w1:t2 2215)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  screen w1:ps2 "$(box "打った$(printf '\033')]0;evil$(printf '\007')字$(printf '\342\200\256')")"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | tr -d '\033\007')" = "$output" ]
  [ "$(printf '%s\n' "$output" | grep -cF "$(printf '\342\200\256')")" -eq 0 ]
  states | grep -qF "|【相手待ち】|1分前|赤"
  states | grep -qF "|【あなた待ち】|2分前|「打った"
}

@test "title モードは返答に見出しがあっても、タブ名の残りと issue タイトルを概要にする" {
  repo ra o/a
  printf 'app title\n' > "$HERDR_ISSUES_SUMMARY"
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 [ログイン] この結論は出ない'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
  [ "$(printf '%s\n' "$output" | grep -cF 'この結論は出ない')" -eq 0 ]
}

@test "last モード（既定）は、issue の無い行で見出しの結論の最初の一文を、30 桁までで概要にする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 'ログイン修正'),$(tab w1:t2 '画面調整')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 [ログイン] `bin/login` を直した。テストも通した'
  reply s2 '## 【回答】 ログイン画面の修正方針をユーザーに決めてもらう必要がある．残りは別'
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|ログイン修正|1分前|bin/login を直した"
  cells | grep -qxF "|画面調整|2分前|ログイン画面の修正方針をユー…"
  [ "$(printf '%s\n' "$output" | grep -cF 'テストも通した')" -eq 0 ]
}

@test "last モードで見出しが無ければ、タブ名の残りと issue タイトルに戻る" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '見出しの無い返答。'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
}

@test "none モードは概要を空にする" {
  repo ra o/a
  printf 'app none\n' > "$HERDR_ISSUES_SUMMARY"
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 結論'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前"
  [ "$(printf '%s\n' "$output" | grep -cE '結論|ログイン修正|の題')" -eq 0 ]
}

@test "概要の設定は PJ ごとに効き、不正な行・モード・コメントは無視する" {
  repo ra o/a
  printf '%s\n' '# comment' '' 'app title' 'lib bogus' 'only-one-word' 'lib none extra' '#x none' > "$HERDR_ISSUES_SUMMARY"
  state "$(ws w1 🤖app),$(ws w2 🤖lib)" "$(tab w1:t1 '#12 ログイン修正'),$(tab w2:t1 '画面調整')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w2:t1 idle s2 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 app の結論'
  reply s2 '## 【完了】 lib の結論'
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
  cells | grep -qxF "|画面調整|2分前|lib の結論"
}

@test "1 件を 1 行で書き、issue・印・札・最終対応・概要の列をそろえる" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '🟢#12 ログイン修正'),$(tab w1:t2 '#130 画面調整')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra")"
  log_at s1 300
  log_at s2 600
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'app' \
    '  #12   🟢  【指示待ち】  5分前   ログイン修正 — o/a の題 12' \
    "$(printf '  #130%6s【作業中】    10分前  画面調整 — o/a の題 130' '')")" ]
}

@test "リポジトリ名だけの見出しの下に並べ、リポジトリの間を空ける" {
  state "$(ws w1 🤖app),$(ws w2 🤖lib)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w2:t1 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w2:t1 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'app' '  alpha  【指示待ち】  1分前' '  beta   【指示待ち】  2分前' '' \
    'lib' '  gamma  【指示待ち】  3分前')" ]
}

@test "最新の見出しの結論が空なら、古い見出しの結論は使わない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  reply s1 '## 【完了】 [a] 古い結論'
  reply s1 '## 【完了】'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|alpha|1分前"
  [ "$(printf '%s\n' "$output" | grep -cF '古い結論')" -eq 0 ]
}

@test "2 MB より前の見出しは使わない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  reply s1 '## 【要判断】 [a] 遠すぎて見えない結論'
  {
    printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"'
    head -c 2200000 /dev/zero | tr '\0' x
    printf '"}]},"timestamp":"%s"}\n' "$(iso $((NOW - 120)))"
  } >> "$(tx s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|alpha|1分前"
  [ "$(printf '%s\n' "$output" | grep -cF '遠すぎて')" -eq 0 ]
}

@test "利用者の依頼文は概要に出さない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  say s1 '"テストが落ちる原因を調べて直してほしい"'
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'dots' '  alpha  【指示待ち】  1分前')" ]
}

@test "タブ名の絵文字は issue と概要の列に出さない" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '2499 🥉 📤'),$(tab w1:t2 'final-judge 新設 🔥'),$(tab w1:t3 '★整理 ✅')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#2499|1分前|o/a の題 2499"
  cells | grep -qxF "|final-judge 新設|2分前"
  cells | grep -qxF "|整理|3分前"
  # A symbol glued to a word is not a marker and is dropped.
  [ "$(printf '%s\n' "$output" | grep -cF "★")" -eq 0 ]
}

@test "長いタブ名は issue の列で 24 桁に切る" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 'とても長いタブの名前がここに入っていて切られる')" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|とても長いタブの名前が…|1分前"
}

@test "リポジトリは最近動いた順に並べる" {
  state "$(ws w1 aaa),$(ws w2 bbb),$(ws w3 ccc),$(ws w4 ddd)" \
    "$(tab w1:t1 a1),$(tab w2:t1 b1),$(tab w2:t2 b2),$(tab w3:t1 c1),$(tab w4:t1 d1)" \
    "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2),$(ag w2:t2 idle s3),$(ag w3:t1 idle s4),$(ag w4:t1 idle s5)"
  reply s1 '## 【要判断】 [a] 決めてほしい'
  log_at s1 3600
  log_at s2 7200
  log_at s3 60
  log_at s4 600
  log_at s5 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(heads | tr '\n' ' ')" = "bbb ddd ccc aaa " ]
}

@test "リポジトリの中は名前順に並べ、新しさや印や herdr の状態では並べ替えない" {
  state "$(ws w1 🤖app)" \
    "$(tab w1:t1 '📤alpha'),$(tab w1:t2 beta),$(tab w1:t3 gamma),$(tab w1:t4 delta),$(tab w1:t5 epsilon)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 working s2),$(ag w1:t3 idle s3),$(ag w1:t4 blocked s4),$(ag w1:t5 idle s5)"
  log_at s1 600
  log_at s2 60
  log_at s4 300
  log_at s5 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  # gamma has no transcript, yet it keeps its place by name.
  [ "$(order 'alpha|beta|gamma|delta|epsilon')" = "alpha beta delta epsilon gamma " ]
}

@test "--once は COLUMNS の幅で、無ければ 160 桁で行を切って … を付ける" {
  repo ra o/a
  state "$(ws w1 🤖dots)" "$(tab w1:t1 "#12 $(printf 'x%.0s' $(seq 1 200))")" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  # The issue, 【指示待ち】, the time and their gaps take 28 of the columns.
  cells | grep -qxF "|#12|1分前|$(printf 'x%.0s' $(seq 1 131))…"
  run env COLUMNS=40 "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|$(printf 'x%.0s' $(seq 1 11))…"
}

@test "🟢 の行はいつでも出し、ほかは今日動いた行だけを出して残りを 放置 N 件 にまとめる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 🟢gamma),$(tab w1:t4 delta)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 blocked s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4)"
  log_at s1 60
  log_at s2 "$DAY"
  log_at s3 $((30 * DAY))
  log_at s4 $((14 * DAY))
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | head -n 1)" = "dots" ]
  cells | grep -qxF "|alpha|1分前"
  printf '%s\n' "$output" | grep -q 'gamma'
  [ "$(printf '%s\n' "$output" | grep -cE 'beta|delta')" -eq 0 ]
  [ "$(printf '%s\n' "$output" | tail -n 1)" = "放置 2 件" ]
}

@test "番号ありはタブ名の残りと issue タイトルを並べて概要にする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 working s1 "$TEST_TMPDIR/ra")"
  log_at s1 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|2分前|ログイン修正 — o/a の題 12"
  [ "$(cat "$TEST_TMPDIR/gh-calls")" = "issue view 12 --repo o/a --json title" ]
}

@test "remote が無ければワークスペース名の対応表からリポジトリを決める" {
  mkdir -p "$TEST_TMPDIR/plain"
  printf '%s\n' '# workspace  owner/repo' 'app  o/mapped' 'bad' > "$HERDR_ISSUES_REPOS"
  state "$(ws w1 🤖app),$(ws w2 other)" \
    "$(tab w1:t1 '2413 🔥'),$(tab w2:t1 '#7 x')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/plain"),$(ag w2:t1 idle s2 "$TEST_TMPDIR/plain")"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#2413|1分前|o/mapped の題 2413"
  cells | grep -qxF "|#7|2分前|x"
  [ "$(cat "$TEST_TMPDIR/gh-calls")" = "issue view 2413 --repo o/mapped --json title" ]
}

@test "remote があれば対応表より remote を使う" {
  repo ra o/a
  printf '%s\n' 'app  o/mapped' > "$HERDR_ISSUES_REPOS"
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 x')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/gh-calls")" = "issue view 12 --repo o/a --json title" ]
}

@test "タブ名の #番号 と、先頭か単独の 2〜5 桁だけを issue 番号として読む" {
  state "$(ws w1 🤖dots)" \
    "$(tab w1:t1 '#304 引数上書き防止'),$(tab w1:t2 'jpu 管理テーブル化 #182'),$(tab w1:t3 '2386 ✅'),$(tab w1:t4 '2499 🥉 📤'),$(tab w1:t5 debug2),$(tab w1:t6 1),$(tab w1:t7 'v2 移行'),$(tab w1:t8 123456)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4),$(ag w1:t5 idle s5),$(ag w1:t6 idle s6),$(ag w1:t7 idle s7),$(ag w1:t8 idle s8)"
  for i in 1 2 3 4 5 6 7 8; do log_at "s$i" $((i * 60)); done
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(rows | sed -E 's/  +/|/g' | cut -d'|' -f2 | tr '\n' ',')" = "1,#182,#304,#2386,#2499,123456,debug2,v2 移行," ]
  # No repository behind these tabs, so gh is never asked.
  [ ! -e "$TEST_TMPDIR/gh-calls" ]
}

@test "先頭に印の付いたタブ名からも issue 番号を読む" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '📤2386 x')" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#2386|1分前|x"
}

@test "同じ issue のタブは 1 件にまとめる" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 前半'),$(tab w1:t2 '#12 後半')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  log_at s1 3600
  log_at s2 300
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | head -n 1)" = "app" ]
  cells | grep -qxF "|#12 (2タブ)|5分前|後半 — o/a の題 12"
  [ "$(cat "$TEST_TMPDIR/gh-calls")" = "issue view 12 --repo o/a --json title" ]
}

@test "同じ issue のまとめでは、印の付いたタブを見せる" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '🟢#12 前半'),$(tab w1:t2 '#12 後半')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  log_at s1 3600
  log_at s2 300
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12 (2タブ)|🟢|5分前|前半 — o/a の題 12"
}

@test "別リポジトリの同じ番号はまとめない" {
  repo ra o/a
  repo rb o/b
  state "$(ws w1 🤖app),$(ws w2 🤖lib)" "$(tab w1:t1 '#12 a'),$(tab w2:t1 '#12 b')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w2:t1 idle s2 "$TEST_TMPDIR/rb")"
  log_at s1 300
  log_at s2 600
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|5分前|a — o/a の題 12"
  cells | grep -qxF "|#12|10分前|b — o/b の題 12"
  [ "$(printf '%s\n' "$output" | grep -cF '(2タブ)')" -eq 0 ]
}

@test "一覧自身のタブは出さない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 board)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  run env HERDR_ISSUES_SELF=w1:t2 "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order 'alpha|board')" = "alpha " ]
  # Without the override it is the tab holding $HERDR_PANE_ID.
  export FAKE_PANE_ID=w1:p9
  export FAKE_PANE='{"result":{"pane":{"pane_id":"w1:p9","tab_id":"w1:t2"}}}'
  run env HERDR_PANE_ID=w1:p9 "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order 'alpha|board')" = "alpha " ]
  # A pane herdr does not know hides nothing.
  run env HERDR_PANE_ID=w1:p8 "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order 'alpha|board')" = "alpha board " ]
}

@test "エージェントのいないタブは出さない" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 terminal)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(order 'alpha|terminal')" = "alpha " ]
}

@test "会話ログの最後の行が途中で切れていれば最終対応は − にして件は出す" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 beta)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 600
  printf '{"type":"assistant","timestamp":"%s","message":{"te' "$(iso $((NOW - 60)))" >> "$(tx s1)"
  log_at s2 300
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|beta|5分前"
  cells | grep -qxF "|alpha|−"
  [ "$(order 'alpha|beta')" = "alpha beta " ]
}

@test "gh が失敗しても一覧を出し、概要はタブ名の残りにする" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正'),$(tab w1:t2 '#13 画面調整')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra")"
  log_at s1 60
  log_at s2 120
  run env FAKE_GH_FAIL=12 "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正"
  cells | grep -qxF "|#13|2分前|画面調整 — o/a の題 13"
  run env GH_BIN="$TEST_TMPDIR/missing" HERDR_ISSUES_CACHE="$TEST_TMPDIR/cache2" "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正"
  cells | grep -qxF "|#13|2分前|画面調整"
}

@test "gh の失敗はキャッシュせず次の実行で引き直す" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run env FAKE_GH_FAIL=12 "$CMD" --once
  [ "$status" -eq 0 ]
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
}

@test "gh の結果をキャッシュし 2 回目は呼ばない" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  first="$output"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$output" = "$first" ]
  [ "$(cat "$TEST_TMPDIR/gh-calls")" = "issue view 12 --repo o/a --json title" ]
  [ -f "$TEST_TMPDIR/cache/o_a_12.json" ]
}

@test "10 分より古いキャッシュは引き直す" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  touch -t "$(stamp $(($(date +%s) - 601)))" "$TEST_TMPDIR/cache/o_a_12.json"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$TEST_TMPDIR/gh-calls")" -eq 2 ]
}

@test "ラベル・ワークスペース名・見出し・印の意味の制御文字は出さない" {
  printf '%s\t%s\n' '🟢' "返事$(printf '\033')[31m待ち" > "$HERDR_MARKS_FILE"
  repo ra o/a
  state "$(ws w1 "🤖do$(u 001b)[2Jts")" "$(tab w1:t1 "🟢#12 x$(u 001b)]0;evil$(u 0007)y$(u 202e)z $(u 001b)[31m赤い文字で書いた概要")" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | tr -d '\033\007')" = "$output" ]
  # U+202E reverses the text after it on screen.
  [ "$(printf '%s\n' "$output" | grep -cF "$(printf '\342\200\256')")" -eq 0 ]
  printf '%s\n' "$output" | grep -qF "赤い文字で書いた概要"
  printf '%s\n' "$output" | grep -qF "🟢"
}

@test "不正な引数は使い方を出して 2 で終わる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  for args in "--bogus" "--once extra" "extra" "-h"; do
    # Unquoted on purpose: each entry is split into its words.
    run --separate-stderr "$CMD" $args
    echo "args=$args"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    printf '%s' "$stderr" | grep -qF "usage: herdr-issues [--once | --json | --jump | --sidebar | --sidebar-toggle | --spaces-toggle | --sidebar-step up|down]"
  done
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "herdr が無い・状態を読めなければ何もせず 0 で終わる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run --separate-stderr env HERDR_BIN="$TEST_TMPDIR/missing" "$CMD" --once
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '%s' "$stderr" | grep -qF "herdr-issues: herdr not found"
  run --separate-stderr env FAKE_HERDR_EXIT=1 "$CMD" --once
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '%s' "$stderr" | grep -qF "herdr-issues:"
  for broken in "not json" '[]' '{"result":{}}' '{"result":{"tabs":"x","agents":"x","workspaces":"x"}}'; do
    for var in FAKE_WS FAKE_TABS FAKE_AGENTS; do
      run --separate-stderr env "$var=$broken" "$CMD" --once
      echo "$var=$broken"
      [ "$status" -eq 0 ]
      [ -z "$output" ]
    done
  done
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "端末でなければ --once を使うよう促して 2 で終わる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  run --separate-stderr "$CMD"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
  printf '%s' "$stderr" | grep -qF -- "--once"
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "端末ではクリックした行のタブへ移ってカーソルもその行へ動き、q で端末を元に戻す" {
  repo ra o/a
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '#21 alpha'),$(tab w1:t2 '#22 beta'),$(tab w1:t3 '#23 gamma ガンマの概要')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s3 "$TEST_TMPDIR/ra")"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  # Newest first: alpha leads and holds the cursor; gamma is last.
  run board 24 100 wait:gamma cursor:alpha click:ガンマの概要 cursor:gamma key:q
  [ "${lines[0]}" = "status=0" ]
  [ "${lines[1]}" = "restored=1" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "agent focus w1:ps3" ]
}

# two_repos: app holds alpha and beta, lib holds gamma; newest first.
two_repos() {
  state "$(ws w1 🤖app),$(ws w2 🤖lib)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w2:t1 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w2:t1 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
}

@test "↑↓ と j/k でカーソルを動かし、見出しや空行は飛ばし、端からは反対の端へ回る" {
  two_repos
  run board 24 100 "wait:↑↓ 選ぶ  Enter 移動" cursor:alpha \
    key:j cursor:beta 'key:\e[B' cursor:gamma key:j cursor:alpha \
    key:k cursor:gamma 'key:\e[A' cursor:beta key:k cursor:alpha key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "herdr が遅くてもカーソルはすぐ動く" {
  two_repos
  export FAKE_SLOW_FILE="$TEST_TMPDIR/slow"
  # Slow from the next fetch on (5 s timer), then keys are pressed during it.
  run board 24 100 wait:gamma cursor:alpha "exec:sh -c 'echo 4 > $FAKE_SLOW_FILE'" "exec:sleep 5.5" \
    key:j cursor:beta key:j cursor:gamma key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
}

@test "d を 2 回でカーソルのタブを閉じ、1 回目は警告だけで、ほかのキーで取り消す" {
  two_repos
  run board 24 100 wait:gamma cursor:alpha key:d "wait:もう一度 d でこのタブを閉じる" key:j \
    "gone:もう一度 d" cursor:beta key:d key:d key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "tab close w1:t2" ]
}

@test "Enter でカーソルの行のタブへ移る" {
  two_repos
  run board 24 100 wait:gamma cursor:alpha key:j key:j cursor:gamma 'key:\r' key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "agent focus w2:ps3" ]
}

@test "修飾キーつきの矢印（ESC[1;9A や ESC O B）でもカーソルが動く" {
  two_repos
  run board 24 100 wait:gamma cursor:alpha 'key:\e[1;9B' cursor:beta 'key:\eOB' cursor:gamma \
    'key:\e[1;9A' cursor:beta 'key:\eOA' cursor:alpha key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
}

@test "新しいタブが前に入って並びがずれても、カーソルは同じタブに付いていく" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4)"
  for i in 1 2 3 4; do log_at "s$i" $((i * 60)); done
  printf '%s' "$FAKE_TABS" > "$TEST_TMPDIR/tabs.json"
  export FAKE_TABS_FILE="$TEST_TMPDIR/tabs.json"
  # aaa sorts before alpha, so every row below it moves down one line.
  printf '{"result":{"tabs":[%s,%s,%s,%s]}}' "$(tab w1:t1 alpha)" "$(tab w1:t2 beta)" "$(tab w1:t3 gamma)" \
    "$(tab w1:t4 aaa)" > "$TEST_TMPDIR/four.json"
  run board 24 100 wait:gamma cursor:alpha key:j cursor:beta "exec:cp $TEST_TMPDIR/four.json $TEST_TMPDIR/tabs.json" \
    wait:aaa cursor:beta key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(order 'aaa|alpha|beta|gamma')" = "aaa alpha beta gamma " ]
}

@test "古い行が一番新しくなっても並びは変わらず、カーソルも同じタブに留まる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  # gamma, the oldest, becomes the newest.
  cp "$(tx s3)" "$TEST_TMPDIR/s3-new.jsonl"
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]},"timestamp":"%s"}\n' \
    "$(iso $((NOW - 10)))" >> "$TEST_TMPDIR/s3-new.jsonl"
  run board 24 100 wait:gamma cursor:alpha key:j cursor:beta "exec:cp $TEST_TMPDIR/s3-new.jsonl $(tx s3)" \
    wait:たった今 cursor:beta key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(order 'alpha|beta|gamma')" = "alpha beta gamma " ]
}

@test "カーソルのタブが消えたら同じ位置に留まる" {
  state "$(ws w1 🤖dots)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  printf '%s' "$FAKE_TABS" > "$TEST_TMPDIR/tabs.json"
  export FAKE_TABS_FILE="$TEST_TMPDIR/tabs.json"
  printf '{"result":{"tabs":[%s,%s]}}' "$(tab w1:t1 alpha)" "$(tab w1:t3 gamma)" > "$TEST_TMPDIR/two.json"
  run board 24 100 wait:gamma cursor:alpha key:j cursor:beta "exec:cp $TEST_TMPDIR/two.json $TEST_TMPDIR/tabs.json" \
    gone:beta cursor:gamma key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(order 'alpha|beta|gamma')" = "alpha gamma " ]
}

@test "一覧を描き直すたびに状態ファイルを見て、書き換わっていれば新しい札を出す" {
  dxp_repo
  dxp_status "$NOW" '"2214": {"label": "相手待ち", "detail": "PR のレビュー"}'
  printf '{"written_at": %s, "issues": {"2214": {"label": "済み"}}}\n' "$NOW" > "$TEST_TMPDIR/next-status.json"
  state "$(ws w1 dxp)" "$(tab w1:t1 2214)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  run board 24 100 "wait:【相手待ち】" "exec:cp $TEST_TMPDIR/next-status.json $HERDR_ISSUES_STATUS_FILE" \
    "wait:【済み】" "gone:【相手待ち】" key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
}

@test "端末では見出しを画面幅いっぱいの 1 色の帯にし、上を 1 行空ける" {
  state "$(ws w1 🤖app),$(ws w2 🔥lib)" "$(tab w1:t1 alpha),$(tab w2:t1 beta)" \
    "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2)"
  log_at s1 60
  log_at s2 120
  run board 24 100 wait:beta 'has:\e[1;97;48;5;24m app ' 'has:\e[1;97;48;5;24m lib ' key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  # The bands span the screen but its spare last column.
  [ "$(printf '%s\n' "$output" | grep -E '^ (app|lib) +$' | awk '{print length($0)}' | tr '\n' ' ')" = "99 99 " ]
  printf '%s\n' "$output" | awk '/^ (app|lib) +$/ { n++; if (prev != "") bad = 1 } { prev = $0 } END { exit !(n == 2 && !bad) }'
}

@test "画面に収まらない行も全部出し、カーソルとホイールに合わせて下へスクロールする" {
  state "$(ws w1 🤖dots)" \
    "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma),$(tab w1:t4 delta),$(tab w1:t5 epsilon),$(tab w1:t6 zeta)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4),$(ag w1:t5 idle s5),$(ag w1:t6 idle s6)"
  for i in 1 2 3 4 5 6; do log_at "s$i" $((i * 60)); done
  # 8 rows: the title and a gap leave 6 for the heading and the rows.
  # By name: alpha beta delta epsilon gamma fit, zeta is below the screen.
  run board 8 100 wait:gamma gone:zeta key:j key:j key:j key:j cursor:gamma \
    'key:\e[<65;5;5M' cursor:zeta wait:zeta gone:dots click:zeta 'key:\e[<64;5;5M' cursor:gamma key:q
  [ "${lines[0]}" = "status=0" ]
  [ "${lines[1]}" = "restored=1" ]
  [ "${lines[2]}" = "frame_rows=8" ]
  no_missed
  [ "$(printf '%s\n' "$output" | grep -cF 'ほか')" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/calls")" = "agent focus w1:ps6" ]
}

@test "まとめた件のクリックは、印の付いたタブか最も新しいタブへ移る" {
  repo ra o/a
  state "$(ws w1 🤖app)" \
    "$(tab w1:t1 '🟢#12 前半'),$(tab w1:t2 '#12 後半'),$(tab w1:t3 '#13 前半'),$(tab w1:t4 '#13 後半')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s3 "$TEST_TMPDIR/ra"),$(ag w1:t4 idle s4 "$TEST_TMPDIR/ra")"
  log_at s1 $((2 * DAY))
  log_at s2 300
  log_at s3 3600
  log_at s4 600
  run board 24 100 "wait:#13 (2タブ)" "click:#12 (2タブ)" "click:#13 (2タブ)" key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'agent focus w1:ps1\nagent focus w1:ps4')" ]
}

@test "クリックは札を決めたペインへ agent focus で移り、working・未送信の入力欄・最も新しい会話の順に選ぶ" {
  repo ra o/a
  state "$(ws w1 🤖app)" \
    "$(tab w1:t1 '🟢#12 前半'),$(tab w1:t2 '#12 後半'),$(tab w1:t3 '#13 x'),$(tab w1:t4 '#14 y'),$(tab w1:t5 '#15 z')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s3 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s4 "$TEST_TMPDIR/ra"),$(ag w1:t4 idle s5 "$TEST_TMPDIR/ra"),$(ag w1:t4 idle s6 "$TEST_TMPDIR/ra"),$(ag w1:t5 idle s7 "$TEST_TMPDIR/ra"),$(ag w1:t5 idle s8 "$TEST_TMPDIR/ra")"
  # #12: the working pane, not the marked tab nor the newer pane.
  log_at s1 60
  log_at s2 120
  # #13: the pane holding unsent text, not the newer one.
  screen w1:ps3 "$(box '送る前の文')"
  log_at s3 600
  log_at s4 180
  # #14: nothing else tells, so the pane that moved last.
  log_at s5 600
  log_at s6 240
  # #15: two panes hold text; the newer one shows and is the one to go to.
  screen w1:ps7 "$(box '古い入力')"
  screen w1:ps8 "$(box '新しい入力')"
  log_at s7 600
  log_at s8 300
  run board 24 120 "wait:#15" "click:#12 (2タブ)" "click:#13" "click:#14" "click:新しい入力" key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'agent focus w1:%s\n' ps2 ps3 ps6 ps8)" ]
}

@test "agent focus に失敗したら、その行のタブへ tab focus で移る" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 '🟢#12 前半'),$(tab w1:t2 '#12 後半')" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra")"
  log_at s1 60
  log_at s2 120
  export FAKE_AGENT_FOCUS_EXIT=1
  run board 24 100 "wait:#12 (2タブ)" "click:#12 (2タブ)" 'key:\r' key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'agent focus w1:ps2\ntab focus w1:t1\nagent focus w1:ps2\ntab focus w1:t1')" ]
}

board_ws() { printf '{"result":{"workspaces":[%s]}}' "$1"; }
board_proc() {
  printf '{"result":{"process_info":{"foreground_processes":[{"argv":["%s","-I"]}]}}}' "$1"
}

@test "--jump: 一覧のスペースが無ければ作って一覧を起動し、そこへ移る" {
  export FAKE_WS="$(board_ws "$(ws w1 🤖app)")"
  export FAKE_CREATE='{"result":{"root_pane":{"pane_id":"wB:p1"},"workspace":{"workspace_id":"wB"}}}'
  run "$CMD" --jump
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$TEST_TMPDIR/calls")" = "workspace create --label 📋 issue 一覧 --no-focus" ]
  [ "$(sed -n 2p "$TEST_TMPDIR/calls")" = "pane run wB:p1 $(cd "$(dirname "$CMD")" && pwd)/herdr-issues" ]
  [ "$(sed -n 3p "$TEST_TMPDIR/calls")" = "workspace focus wB" ]
  [ "$(wc -l < "$TEST_TMPDIR/calls")" -eq 3 ]
}

@test "--jump: 一覧が動いていれば起動し直さず移るだけ" {
  export FAKE_WS="$(board_ws "$(ws w1 🤖app),$(ws wB '📋 issue 一覧')")"
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"wB:p1"}]}}'
  export FAKE_PROC="$(board_proc herdr-issues)"
  run "$CMD" --jump
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/calls")" = "workspace focus wB" ]
}

@test "--jump: 一覧が止まっていれば起動し直す" {
  export FAKE_WS="$(board_ws "$(ws wB '📋 issue 一覧')")"
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"wB:p1"}]}}'
  export FAKE_PROC="$(board_proc -zsh)"
  run "$CMD" --jump
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'pane run wB:p1 %s\nworkspace focus wB' "$(cd "$(dirname "$CMD")" && pwd)/herdr-issues")" ]
}

@test "--jump: 一覧のスペースが 2 つあれば 1 つだけ残して閉じる" {
  export FAKE_WS="$(board_ws "$(ws wB '📋 issue 一覧'),$(ws w1 🤖app),$(ws wC '📋 issue 一覧')")"
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"wB:p1"}]}}'
  export FAKE_PROC="$(board_proc herdr-issues)"
  run "$CMD" --jump
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'workspace close wC\nworkspace focus wB')" ]
}

@test "--jump: herdr が読めなければ何もせず 1 で終わる" {
  run env FAKE_HERDR_EXIT=1 "$CMD" --jump
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TMPDIR/calls" ]
}






@test "見出しを付けたタブは、その名前の見出しの下に出し、並べ替えの順にも従う" {
  printf '%s\t%s\n' 'b' '基盤まわり' 'c' '基盤まわり' 'x' '' > "$HERDR_ISSUES_GROUPS"
  state "$(ws w1 app),$(ws w2 lib)" "$(tab w1:t1 a),$(tab w2:t1 b),$(tab w1:t2 c)" \
    "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2),$(ag w1:t2 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -vE '^ |^$' | tr '\n' ' ')" = "基盤まわり ラベルなし " ]
  printf '%s\n' "$output" | grep -A2 -xF '基盤まわり' | grep -qF '  b'
  printf '%s\n' "$output" | grep -A2 -xF '基盤まわり' | grep -qF '  c'
}

@test "見出しの名前は Enter で決まり、Esc で取り消し、Backspace は 1 文字ずつ消す" {
  run python3 - "$CMD" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
# Only take_text, lifted out of the embedded program.
fn = re.search(r"^def take_text\(.*?(?=^\S)", src, re.S | re.M).group(0)
ns = {"re": re}
exec(fn, ns)
t = ns["take_text"]
assert t(b"", "基盤".encode()) == (None, "基盤".encode())
assert t("基盤".encode(), b"\x7f") == (None, "基".encode())
assert t("基".encode(), b"\r") == ("基".encode(), "基".encode())
assert t(b"ab", b"\x1b")[0] is False
assert t(b"ab", b"\x1b[A") == (None, b"ab")
print("ok")
PY
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
}

@test "登録されていないラベルを付けたタブは、ラベルの無い行と一緒に、登録済みのその他に入る" {
  printf '%s\t%s\n' 'b' '基盤まわり' 'c' '消したラベル' > "$HERDR_ISSUES_GROUPS"
  printf '%s\n' '基盤まわり' 'その他' > "$HERDR_ISSUES_LABELS"
  state "$(ws w1 app),$(ws w2 lib)" "$(tab w1:t1 a),$(tab w2:t1 b),$(tab w1:t2 c)" \
    "$(ag w1:t1 idle s1),$(ag w2:t1 idle s2),$(ag w1:t2 idle s3)"
  log_at s1 60
  log_at s2 120
  log_at s3 180
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -vE '^ |^$' | tr '\n' ' ')" = "基盤まわり その他 " ]
  ! printf '%s\n' "$output" | grep -qF '消したラベル'
}

@test "AI の要約が使えれば、最後の返答をその 1 文にし、同じ返答では二度呼ばない" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 'ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 [ログイン] `bin/login` を直した。テストも通した'
  log_at s1 60
  export HERDR_ISSUES_AI=1
  export HERDR_ISSUES_AI_CMD="cat > '$TEST_TMPDIR/ai-in'; echo call >> '$TEST_TMPDIR/ai-calls'; echo 'ログインの不具合を直した。'"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|ログイン修正|1分前|ログインの不具合を直した"
  [ -s "$TEST_TMPDIR/ai-in" ]
  run "$CMD" --once
  cells | grep -qxF "|ログイン修正|1分前|ログインの不具合を直した"
  [ "$(wc -l < "$TEST_TMPDIR/ai-calls")" -eq 1 ]
}

@test "AI の要約が失敗・空なら、見出しの結論に戻る" {
  repo ra o/a
  state "$(ws w1 🤖app)" "$(tab w1:t1 'ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 [ログイン] `bin/login` を直した。テストも通した'
  log_at s1 60
  export HERDR_ISSUES_AI=1
  export HERDR_ISSUES_AI_CMD="exit 1"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  cells | grep -qxF "|ログイン修正|1分前|bin/login を直した"
}

@test "ラベルは Claude の会話に付くので、タブ名を変えても外れない" {
  printf '%s\n' '基盤まわり' > "$HERDR_ISSUES_LABELS"
  printf 'session:s1\t基盤まわり\nold-name\t基盤まわり\n' > "$HERDR_ISSUES_GROUPS"
  state "$(ws w1 app)" "$(tab w1:t1 '新しい名前'),$(tab w1:t2 other)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -A1 -xF '基盤まわり' | grep -qF '新しい名前'
  ! printf '%s\n' "$output" | grep -A1 -xF '基盤まわり' | grep -qF 'other'
}

@test "タブ名で覚えたラベルは、見つけた時点で会話に移し、その後タブ名を変えても外れない" {
  printf '%s\n' '基盤まわり' > "$HERDR_ISSUES_LABELS"
  printf 'old-name\t基盤まわり\n' > "$HERDR_ISSUES_GROUPS"
  state "$(ws w1 app)" "$(tab w1:t1 old-name),$(tab w1:t2 other)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  log_at s1 60
  log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(cat "$HERDR_ISSUES_GROUPS")" = "$(printf 'session:s1\t基盤まわり')" ]
  state "$(ws w1 app)" "$(tab w1:t1 new-name),$(tab w1:t2 other)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  run "$CMD" --once
  printf '%s\n' "$output" | grep -A1 -xF '基盤まわり' | grep -qF 'new-name'
}

# jq_rows: the --json output as "repo|number|tag|summary|age_seconds" lines, in output order.
jq_rows() {
  printf '%s' "$output" | python3 -I -c '
import json, sys
for r in json.load(sys.stdin):
    assert set(r) == {"repo", "repos", "number", "tag", "summary", "age_seconds"}, r
    assert isinstance(r["summary"], str) and isinstance(r["age_seconds"], int), r
    print("%s|%s|%s|%s|%s" % (r["repo"] or "null", json.dumps(r["number"]), r["tag"], r["summary"], r["age_seconds"]))'
}

@test "--json はタブごとに repo・番号・札の語・要約・経過秒を JSON の配列で 1 回出す" {
  repo ra o/a
  repo rb o/b
  state "$(ws w1 app)" "$(tab w1:t1 '#12 ログイン修正'),$(tab w1:t2 '#13 画面調整'),$(tab w1:t3 alpha)" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 working s2 "$TEST_TMPDIR/ra"),$(ag w1:t3 idle s3 "$TEST_TMPDIR/rb")"
  reply s1 '## 【相手待ち】 レビューを待っている'
  log_at s1 60
  log_at s2 120
  # Two days old: --once folds it into 放置, --json still lists it.
  log_at s3 $((2 * DAY))
  run "$CMD" --json
  [ "$status" -eq 0 ]
  # No colour and no table: the whole output is one JSON value.
  [[ "$output" != *$'\e'* ]]
  run -0 jq_rows
  printf '%s\n' "$output" | grep -qxF "o/a|12|相手待ち|ログイン修正 — o/a の題 12|60"
  printf '%s\n' "$output" | grep -qxF "o/a|13|作業中|画面調整 — o/a の題 13|120"
  printf '%s\n' "$output" | grep -qxF "o/b|null|指示待ち||$((2 * DAY))"
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 3 ]
}

@test "--json の札は【】を外した語で、未送信の文字があればあなた待ちにする" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 30
  screen w1:ps1 "$(box 'まだ送っていない')"
  run "$CMD" --json
  [ "$status" -eq 0 ]
  run -0 jq_rows
  [ "$output" = "null|null|あなた待ち||30" ]
}

@test "--json はタブが無ければ空の配列を出す" {
  state "$(ws w1 app)" "" ""
  run "$CMD" --json
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "リポジトリの分からないタブでも、状態ファイルにある番号なら dxp の行にまとめる" {
  dxp_repo
  dxp_status "$NOW" '"2418": {"label": "作業中", "title": "実装"}'
  state "$(ws w1 dxp),$(ws w9 ctl)" "$(tab w9:t1 '2418 🔥'),$(tab w9:t2 2999)" "$(ag w9:t1 idle s1),$(ag w9:t2 idle s2)"
  log_at s1 60; log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c '#2418')" -eq 1 ]
  ! printf '%s\n' "$output" | grep -q 'タブがありません'
  states | grep -q '^|#2418|【あなた待ち】|1分前|'
  # A number the file does not list stays outside dxp.
  ! states | grep -q '^|#2999|.*acme/dxp'
}

@test "状態ファイルが相手待ちなら、判断を求める見出しや未送信の入力があっても【相手待ち】にし、blocked だけは許可待ちにする" {
  dxp_repo
  dxp_status "$NOW" '"2418": {"label": "相手待ち", "detail": "PR #2551 のレビュー"}, "2419": {"label": "相手待ち"}, "2420": {"label": "相手待ち"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2418),$(tab w1:t2 2419),$(tab w1:t3 2420)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 blocked s3)"
  for i in 1 2 3; do log_at "s$i" $((i * 60)); done
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"## 【要判断】\\nどうしますか"}]},"timestamp":"%s"}\n' "$(iso $((NOW - 60)))" >> "$(tx s1)"
  screen w1:ps2 "$(box "打ちかけ")"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q '^|#2418|【相手待ち】|.*PR #2551 のレビュー'
  states | grep -q '^|#2419|【相手待ち】|'
  states | grep -q '^|#2420|【あなた待ち】|.*許可待ち'
}

@test "dxp の行は、タブがどのワークスペースにあっても dxp の見出しの下にまとめる" {
  dxp_repo
  dxp_status "$NOW" '"2418": {"label": "相手待ち"}, "2430": {"label": "未着手"}'
  state "$(ws w1 dxp),$(ws w9 obsidian)" "$(tab w9:t1 2418),$(tab w1:t1 2430)" "$(ag w9:t1 idle s1),$(ag w1:t1 idle s2)"
  log_at s1 60; log_at s2 120
  run "$CMD" --once
  [ "$status" -eq 0 ]
  ! printf '%s\n' "$output" | grep -qx ' *obsidian'
  [ "$(printf '%s\n' "$output" | sed -n '/^ *dxp$/,/^$/p' | grep -c '#24')" -eq 2 ]
}

@test "Claude のいる行は、時刻の後ろにそのペインの番号（ワークスペースを除いた id）を出す" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  HERDR_ISSUES_SESSION=1 run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -qxF "|#12|【指示待ち】|1分前|ps1|ログイン修正 — o/a の題 12"
  HERDR_ISSUES_SESSION=0 run "$CMD" --once
  [ "$(printf '%s\n' "$output" | grep -c ps1)" -eq 0 ]
}

@test "issue の行は、最後の返答の要約ではなく issue の題を出す" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  reply s1 '## 【完了】 bin/login を直した'
  log_at s1 60
  run "$CMD" --once
  cells | grep -qxF "|#12|1分前|ログイン修正 — o/a の題 12"
}

@test "同期が状態ファイルを書いた後に Claude が判断を求めたら、相手待ちでも【あなた待ち】にする" {
  dxp_repo
  dxp_status "$((NOW - 600))" '"2418": {"label": "相手待ち"}, "2419": {"label": "相手待ち"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2418),$(tab w1:t2 2419)" "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2)"
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"## 【要判断】\\n草案を見て"}]},"timestamp":"%s"}\n' "$(iso $((NOW - 60)))" >> "$(tx s1)"
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"## 【要判断】\\n古い質問"}]},"timestamp":"%s"}\n' "$(iso $((NOW - 1200)))" >> "$(tx s2)"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q '^|#2418|【あなた待ち】|.*判断の依頼'
  states | grep -q '^|#2419|【相手待ち】|'
}

@test "返答の先頭がバッククォートで囲んだ【要判断】でも、done のペインなら【あなた待ち】判断の依頼にする" {
  dxp_repo
  dxp_status "$((NOW - 600))" '"2442": {"label": "相手待ち"}'
  state "$(ws w1 dxp)" "$(tab w1:t1 2442)" "$(ag w1:t1 done s1)"
  mkdir -p "$TEST_TMPDIR/acct/projects/p"
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"`【要判断】`\\n\\n`照合テストが未了`"}]},"timestamp":"%s"}\n' "$(iso $((NOW - 60)))" >> "$(tx s1)"
  run "$CMD" --once
  [ "$status" -eq 0 ]
  states | grep -q '^|#2442|【あなた待ち】|.*判断の依頼'
}

@test "取得で予期しない例外が出ても固まらずにその旨を出し、ファイルが直れば自分で読み直して戻る" {
  repo ra o/a
  state "$(ws w1 🤖dots)" "$(tab w1:t1 '#21 alpha')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  good="$CMD"
  CMD="$TEST_TMPDIR/herdr-issues"
  # A half-edited file: the fetch raises something build does not expect.
  sed "s/^        rows, stale = build(t, me)\$/        raise NameError(\"since\")/" "$good" > "$CMD"
  chmod +x "$CMD"
  grep -qF 'raise NameError("since")' "$CMD"
  run board 24 100 wait:NameError "exec:cp $good $CMD" wait:alpha key:q
  [ "${lines[0]}" = "status=0" ]
  no_missed
}

@test "--jump: 一覧のスペースにほかのタブがあっても、一覧のタブへ移る" {
  export FAKE_WS="$(board_ws "$(ws wB '📋 issue 一覧')")"
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"wB:p1","tab_id":"wB:t1"},{"pane_id":"wB:p9","tab_id":"wB:t2"}]}}'
  export FAKE_PROC="$(board_proc herdr-issues)"
  run "$CMD" --jump
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'workspace focus wB\ntab focus wB:t1')" ]
}

@test "--sidebar は 1 件を 2 行にし、1 行目に印・issue・題、2 行目に札と最終対応を出す" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '🟢#12 ログイン修正'),$(tab w1:t2 beta)" \
    "$(ag w1:t1 working s1 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s2)"
  log_at s1 60; log_at s2 120
  COLUMNS=34 run "$CMD" --once --sidebar
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q '^  🟢 #12 ログイン'
  printf '%s\n' "$output" | grep -qx '    作業中 · 1分前'
  printf '%s\n' "$output" | grep -qx '  beta'
  printf '%s\n' "$output" | grep -qx '    指示待ち · 2分前'
  # The wide board's columns are not there.
  n=$(printf '%s\n' "$output" | grep -c '【') || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar の 1 行目は幅で切る" {
  state "$(ws w1 app)" "$(tab w1:t1 'とても長いタブの名前でサイドバーの幅を超えるもの')" "$(ag w1:t1 idle s1)"
  log_at s1 60
  COLUMNS=20 run "$CMD" --once --sidebar
  [ "$status" -eq 0 ]
  while IFS= read -r line; do
    w=$(printf '%s' "$line" | python3 -c 'import sys,unicodedata;print(sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in sys.stdin.read()))')
    [ "$w" -le 34 ]
  done <<< "$output"
  printf '%s\n' "$output" | grep -qF '…'
}

@test "--sidebar は今日動いた行だけを出し、🟢・時刻の無い行・昨日の行は 放置 に数える" {
  state "$(ws w1 app)" "$(tab w1:t1 today),$(tab w1:t2 '🟢old'),$(tab w1:t3 yesterday),$(tab w1:t4 nolog)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3),$(ag w1:t4 idle s4)"
  log_at s1 60; log_at s2 $((2 * DAY)); log_at s3 $((DAY + 60))
  COLUMNS=34 run "$CMD" --once --sidebar
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '  today'
  n=$(printf '%s\n' "$output" | grep -cE 'old|yesterday|nolog') || n=0
  [ "$n" -eq 0 ]
  printf '%s\n' "$output" | grep -qx '放置 3 件'
  # The wide board still keeps the 🟢 row.
  run "$CMD" --once
  printf '%s\n' "$output" | grep -qF 'old'
}

@test "--sidebar は q・Ctrl-C で終わらず、dd でもタブを閉じない" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha key:q key:dd 'key:\x03'
  # Still running when the harness gave up on it.
  [ "${lines[0]}" = "status=None" ]
  n=$(grep -c 'tab close' "$TEST_TMPDIR/calls" 2>/dev/null) || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar-toggle は Ghostty の左の分割で --sidebar を動かし、入力を元の端末へ戻す" {
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  grep -qF 'split t direction left with configuration cfg' "$TEST_TMPDIR/osa-calls"
  grep -qF "$(cd "$(dirname "$CMD")" && pwd)/herdr-issues --sidebar" "$TEST_TMPDIR/osa-calls"
  grep -qF 'HERDR_ISSUES_SELF= exec' "$TEST_TMPDIR/osa-calls"
  grep -qx '    focus t' "$TEST_TMPDIR/osa-calls"
  [ ! -e "$TEST_TMPDIR/calls" ]
}

@test "--sidebar-toggle は動いているサイドバーが前面のタブにあれば、終わらせず herdr の端末の拡大を切り替えるだけ" {
  mkdir -p "$HERDR_ISSUES_CACHE"
  bash -c 'exec -a herdr-issues sleep 30' &
  pid=$!
  echo "$pid" > "$HERDR_ISSUES_CACHE/sidebar.pid"
  for _ in 1 2 3 4 5 6 7 8 9 10; do ps -o command= -p "$pid" | grep -q '^herdr-issues' && break; sleep 0.1; done
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  kill -0 "$pid"
  kill "$pid" 2>/dev/null || true
  [ "$(grep -cx -- '---' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
  grep -qxF 'args: yes no' "$TEST_TMPDIR/osa-calls"
  [ -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
  n=$(grep -c 'close term' "$TEST_TMPDIR/osa-calls") || n=0
  [ "$n" -eq 0 ]
  n=$(grep -c 'split t direction left' "$TEST_TMPDIR/osa-calls") || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar-toggle は動いているサイドバーが前面のタブに無ければ終わらせるだけで、新しく開かない" {
  export FAKE_OSA_ZOOM=absent
  mkdir -p "$HERDR_ISSUES_CACHE"
  bash -c 'exec -a herdr-issues sleep 30' &
  pid=$!
  echo "$pid" > "$HERDR_ISSUES_CACHE/sidebar.pid"
  # The name shows once exec has run.
  for _ in 1 2 3 4 5 6 7 8 9 10; do ps -o command= -p "$pid" | grep -q '^herdr-issues' && break; sleep 0.1; done
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  n=$(grep -c 'split t direction left' "$TEST_TMPDIR/osa-calls") || n=0
  [ "$n" -eq 0 ]
  grep -qF 'close term' "$TEST_TMPDIR/osa-calls"
  for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid"; false; fi
}

@test "--sidebar-toggle は pid の控えが別のプロセスを指していれば、それを終わらせずに開く" {
  mkdir -p "$HERDR_ISSUES_CACHE"
  sleep 30 &
  pid=$!
  echo "$pid" > "$HERDR_ISSUES_CACHE/sidebar.pid"
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  kill -0 "$pid"
  kill "$pid"
  grep -qF 'split t direction left' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar-toggle は動いていないサイドバーの枠が残っていれば、片付けてから 1 つ開く" {
  FAKE_OSA_CLOSED=2 run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  grep -qF 'close term' "$TEST_TMPDIR/osa-calls"
  [ "$(grep -c 'split t direction left' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
}

@test "--sidebar-toggle は開いた直後にもう一度押されたら、まだ題の無い分割を id で閉じ、2 つ目を開かない" {
  export FAKE_OSA_ID=AAAA-1111
  run "$CMD" --sidebar-toggle
  [ "$(cat "$HERDR_ISSUES_CACHE/sidebar.id")" = "AAAA-1111" ]
  # The sidebar has not started: no pid, and its split has no title yet.
  FAKE_OSA_CLOSED=1 FAKE_OSA_ID=NEW-2 run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  grep -qF 'id of term is "AAAA-1111"' "$TEST_TMPDIR/osa-calls"
  grep -qxF '  if n > 0 then return "closed"' "$TEST_TMPDIR/osa-calls"
  # No second split was recorded.
  [ "$(cat "$HERDR_ISSUES_CACHE/sidebar.id")" = "AAAA-1111" ]
}

@test "--sidebar-toggle は id の控えが古ければ、残った分割を片付けてから開く" {
  mkdir -p "$HERDR_ISSUES_CACHE"
  echo "BBBB-2222" > "$HERDR_ISSUES_CACHE/sidebar.id"
  touch -t 202001010000 "$HERDR_ISSUES_CACHE/sidebar.id"
  FAKE_OSA_CLOSED=1 FAKE_OSA_ID=NEW-3 run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  grep -qxF '  if false then return "closed"' "$TEST_TMPDIR/osa-calls"
  [ "$(cat "$HERDR_ISSUES_CACHE/sidebar.id")" = "NEW-3" ]
}

@test "--sidebar-toggle は id の控えに AppleScript を壊す文字があっても取り除いて使う" {
  mkdir -p "$HERDR_ISSUES_CACHE"
  printf 'CC" then beep\n' > "$HERDR_ISSUES_CACHE/sidebar.id"
  run "$CMD" --sidebar-toggle
  grep -qF 'id of term is "CCebee"' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar-toggle は Ghostty を分けられなければ失敗を返す" {
  FAKE_OSA_EXIT=1 run --separate-stderr "$CMD" --sidebar-toggle
  [ "$status" -eq 1 ]
  printf '%s' "$stderr" | grep -qF 'could not reach Ghostty'
}

@test "--sidebar は起動時に pid を置き、画素の幅が分からなければ自分を詰めない" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  HERDR_ISSUES_SIDEBAR=1 run board 24 100 wait:alpha
  no_missed
  [ -s "$HERDR_ISSUES_CACHE/sidebar.pid" ]
  # The harness pty reports no pixel size, so there is nothing to resize by.
  n=$(grep -c 'resize_split' "$TEST_TMPDIR/osa-calls" 2>/dev/null) || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar は行を押したら入力を herdr の端末へ戻し、横長の一覧では戻さない" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha click:alpha
  no_missed
  grep -qF 'if name of x is not "herdr-sidebar" then' "$TEST_TMPDIR/osa-calls"
  grep -qx 'agent focus w1:ps1' "$TEST_TMPDIR/calls"
  : > "$TEST_TMPDIR/osa-calls"
  run board 24 100 wait:alpha click:alpha key:q
  no_missed
  [ ! -s "$TEST_TMPDIR/osa-calls" ]
}

# layout_at <x>: herdr's layout of the pressing pane, its panes starting at column x.
layout_at() {
  export HERDR_ACTIVE_PANE_ID=w1:p1
  export FAKE_LAYOUT="{\"result\":{\"layout\":{\"area\":{\"height\":40,\"width\":150,\"x\":$1,\"y\":1},\"panes\":[{\"pane_id\":\"w1:p1\",\"rect\":{\"x\":$1,\"width\":150}}]}}}"
}

@test "--sidebar は spaces タブを押すと herdr 本体のサイドバーを出して終わる" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  # The sidebar has no herdr pane: herdr's sidebar is read from the focused tab.
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"app","focused":true,"active_tab_id":"w1:t1"}]}}'
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p1","tab_id":"w1:t1"}]}}'
  export FAKE_LAYOUT='{"result":{"layout":{"panes":[{"pane_id":"w1:p1","rect":{"x":0,"width":150}}]}}}'
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha click:spaces
  no_missed
  [ "${lines[0]}" = "status=0" ]
  grep -qF 'perform action "csi:20;6~" on term' "$TEST_TMPDIR/osa-calls"
  # Then it closes its own split.
  grep -qF 'close term' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar の spaces タブは、herdr 本体のサイドバーが出ていれば送らずに終わる" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  export FAKE_WS='{"result":{"workspaces":[{"workspace_id":"w1","label":"app","focused":true,"active_tab_id":"w1:t1"}]}}'
  export FAKE_PANES='{"result":{"panes":[{"pane_id":"w1:p1","tab_id":"w1:t1"}]}}'
  export FAKE_LAYOUT='{"result":{"layout":{"panes":[{"pane_id":"w1:p1","rect":{"x":26,"width":150}}]}}}'
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha click:spaces
  [ "${lines[0]}" = "status=0" ]
  n=$(grep -c 'csi:20;6~' "$TEST_TMPDIR/osa-calls" 2>/dev/null) || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar は最初の読み込みが遅くても、すぐにタブの行と読み込み中を出す" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  export FAKE_SLOW_FILE="$TEST_TMPDIR/slow"
  echo 2 > "$FAKE_SLOW_FILE"
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:読み込み中
  no_missed
}

@test "--sidebar-toggle は隠すときと、herdr 本体のサイドバーが畳まれているときは、本体に触らない" {
  layout_at 0
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  n=$(grep -c 'csi:20;6~' "$TEST_TMPDIR/osa-calls") || n=0
  [ "$n" -eq 0 ]
  running_sidebar
  : > "$TEST_TMPDIR/osa-calls"
  layout_at 26
  run "$CMD" --sidebar-toggle
  kill "$sb" 2>/dev/null || true
  grep -qxF 'args: yes no' "$TEST_TMPDIR/osa-calls"
}

@test "動き続ける一覧は gh の答えを待たずに行を出し、題は届いたあとで付ける" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  export FAKE_GH_SLEEP=5
  HERDR_ISSUES_SIDEBAR=1 run board 24 60 wait:'#12'
  no_missed
  # The row came before gh answered.
  n=$(printf '%s\n' "$output" | grep -c 'o/a の題 12') || n=0
  [ "$n" -eq 0 ]
}

@test "--once は今までどおり gh の答えを待って題を出す" {
  repo ra o/a
  state "$(ws w1 app)" "$(tab w1:t1 '#12 ログイン修正')" "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra")"
  log_at s1 60
  export FAKE_GH_SLEEP=1
  run "$CMD" --once
  printf '%s\n' "$output" | grep -qF 'o/a の題 12'
}

@test "--sidebar-toggle は分割を作ったその場で、herdr の幅の半分から SIDEBAR_WIDTH 桁まで詰める" {
  layout_at 0
  export FAKE_LAYOUT='{"result":{"layout":{"panes":[{"pane_id":"w1:p1","rect":{"x":0,"width":200}},{"pane_id":"w1:p2","rect":{"x":200,"width":38}}]}}}'
  mkdir -p "$HERDR_ISSUES_CACHE"
  echo 10 > "$HERDR_ISSUES_CACHE/sidebar.cell"
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  # herdr is 238 columns: each half 119, less 22, at 10 units a column.
  grep -qx '    perform action "resize_split:left,970" on s' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar-toggle は 1 桁の画素数の控えが無いか壊れていれば 8 を使い、herdr の幅が分からなければ詰めない" {
  layout_at 0
  export FAKE_LAYOUT='{"result":{"layout":{"panes":[{"pane_id":"w1:p1","rect":{"x":0,"width":134}}]}}}'
  run "$CMD" --sidebar-toggle
  grep -qx '    perform action "resize_split:left,360" on s' "$TEST_TMPDIR/osa-calls"
  : > "$TEST_TMPDIR/osa-calls"
  rm -f "$HERDR_ISSUES_CACHE/sidebar.id"
  echo 999 > "$HERDR_ISSUES_CACHE/sidebar.cell"
  run "$CMD" --sidebar-toggle
  grep -qx '    perform action "resize_split:left,360" on s' "$TEST_TMPDIR/osa-calls"
  : > "$TEST_TMPDIR/osa-calls"
  rm -f "$HERDR_ISSUES_CACHE/sidebar.id"
  unset FAKE_LAYOUT HERDR_ACTIVE_PANE_ID
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  n=$(grep -c 'resize_split' "$TEST_TMPDIR/osa-calls") || n=0
  [ "$n" -eq 0 ]
  grep -qF 'split t direction left' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar は終わるとき自分の分割を閉じ、新しいサイドバーに代わられていれば閉じない" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha \
    "exec:sh -c 'kill -TERM \$(cat $HERDR_ISSUES_CACHE/sidebar.pid)'"
  [ "${lines[0]}" = "status=0" ]
  grep -qF 'close term' "$TEST_TMPDIR/osa-calls"
  # A newer sidebar's pid in the file: the old one leaves its split alone.
  : > "$TEST_TMPDIR/osa-calls"
  bash -c 'exec -a herdr-issues sleep 30' &
  newer=$!
  # Only the sidebar under test: its pid, read before the newer one replaces it.
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:alpha \
    "exec:sh -c 'p=\$(cat $HERDR_ISSUES_CACHE/sidebar.pid); echo $newer > $HERDR_ISSUES_CACHE/sidebar.pid; kill -TERM \$p'"
  kill "$newer" 2>/dev/null || true
  n=$(grep -c 'close term' "$TEST_TMPDIR/osa-calls" 2>/dev/null) || n=0
  [ "$n" -eq 0 ]
}

@test "--sidebar-toggle は開くとき osascript を 1 回だけ呼び、片付け・分割・幅詰めを 1 つにまとめる" {
  layout_at 0
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  [ "$(grep -cx -- '---' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
  grep -qF 'close term' "$TEST_TMPDIR/osa-calls"
  grep -qF 'split t direction left' "$TEST_TMPDIR/osa-calls"
}

@test "--sidebar-toggle は分割に失敗したら could not split と言い、id を控えない" {
  FAKE_OSA_ID=failed run --separate-stderr "$CMD" --sidebar-toggle
  [ "$status" -eq 1 ]
  printf '%s' "$stderr" | grep -qF 'could not split the Ghostty window'
  [ ! -e "$HERDR_ISSUES_CACHE/sidebar.id" ]
}

@test "--sidebar-toggle は同じ幅で前に合った画素数の控えを使い、幅が違えば見積もりに戻る" {
  layout_at 0
  export FAKE_LAYOUT='{"result":{"layout":{"panes":[{"pane_id":"w1:p1","rect":{"x":0,"width":238}}]}}}'
  mkdir -p "$HERDR_ISSUES_CACHE"
  echo "238 693" > "$HERDR_ISSUES_CACHE/sidebar.fit"
  run "$CMD" --sidebar-toggle
  grep -qx '    perform action "resize_split:left,693" on s' "$TEST_TMPDIR/osa-calls"
  : > "$TEST_TMPDIR/osa-calls"
  rm -f "$HERDR_ISSUES_CACHE/sidebar.id"
  echo "200 693" > "$HERDR_ISSUES_CACHE/sidebar.fit"
  run "$CMD" --sidebar-toggle
  # 238 columns: each half 119, less 22, at 8 units a column.
  grep -qx '    perform action "resize_split:left,776" on s' "$TEST_TMPDIR/osa-calls"
  [ "$(cat "$HERDR_ISSUES_CACHE/sidebar.fit")" = "238 776" ]
}

@test "--sidebar は起動時に幅を直したら、その分を画素数の控えに足して次の開きに渡す" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha)" "$(ag w1:t1 idle s1)"
  log_at s1 60
  mkdir -p "$HERDR_ISSUES_CACHE"
  echo "238 680" > "$HERDR_ISSUES_CACHE/sidebar.fit"
  # 24 columns at 8 units a column: two too wide, so 16 more units were needed.
  BOARD_XPIXEL=192 HERDR_ISSUES_SIDEBAR=1 run board 24 24 wait:alpha "exec:sleep 0.6"
  grep -qF 'perform action "resize_split:left,16" on x' "$TEST_TMPDIR/osa-calls"
  read -r cols px < "$HERDR_ISSUES_CACHE/sidebar.fit"
  [ "$cols" -eq 238 ]
  # The pty never narrows, so each try adds 16: at least one was added.
  [ "$px" -ge 696 ]
}

# running_sidebar: a process the toggle takes for a running sidebar; its pid in $sb.
running_sidebar() {
  mkdir -p "$HERDR_ISSUES_CACHE"
  bash -c 'exec -a herdr-issues sleep 30' &
  sb=$!
  echo "$sb" > "$HERDR_ISSUES_CACHE/sidebar.pid"
  for _ in 1 2 3 4 5 6 7 8 9 10; do ps -o command= -p "$sb" | grep -q '^herdr-issues' && break; sleep 0.1; done
}

@test "--sidebar-toggle は隠したサイドバーを出すとき、herdr 本体のサイドバーが出ていれば同じ一手で畳む" {
  running_sidebar
  : > "$HERDR_ISSUES_CACHE/sidebar.hidden"
  layout_at 26
  run "$CMD" --sidebar-toggle
  kill "$sb" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ "$(grep -cx -- '---' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
  grep -qxF 'args: yes yes' "$TEST_TMPDIR/osa-calls"
  [ ! -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--sidebar-toggle は隠したサイドバーを出すとき、herdr 本体のサイドバーが畳まれていれば触らない" {
  running_sidebar
  : > "$HERDR_ISSUES_CACHE/sidebar.hidden"
  layout_at 0
  run "$CMD" --sidebar-toggle
  kill "$sb" 2>/dev/null || true
  grep -qxF 'args: yes no' "$TEST_TMPDIR/osa-calls"
  [ ! -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--spaces-toggle は herdr 本体のサイドバーを出すとき、出ている自作のサイドバーを同じ一手で隠す" {
  running_sidebar
  layout_at 0
  run "$CMD" --spaces-toggle
  kill "$sb" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ "$(grep -cx -- '---' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
  grep -qxF 'args: yes yes' "$TEST_TMPDIR/osa-calls"
  [ -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--spaces-toggle は herdr 本体のサイドバーが出ていれば畳むだけで、自作のサイドバーは隠したまま" {
  running_sidebar
  : > "$HERDR_ISSUES_CACHE/sidebar.hidden"
  layout_at 26
  run "$CMD" --spaces-toggle
  kill "$sb" 2>/dev/null || true
  grep -qxF 'args: no yes' "$TEST_TMPDIR/osa-calls"
  [ -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--spaces-toggle は自作のサイドバーが無ければ herdr 本体のサイドバーを切り替えるだけ" {
  layout_at 0
  run "$CMD" --spaces-toggle
  [ "$status" -eq 0 ]
  grep -qxF 'args: no yes' "$TEST_TMPDIR/osa-calls"
  [ ! -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--sidebar-toggle は分割を作るとき、herdr 本体のサイドバーが出ていれば同じスクリプトで畳み、隠した印を消す" {
  layout_at 26
  mkdir -p "$HERDR_ISSUES_CACHE"
  : > "$HERDR_ISSUES_CACHE/sidebar.hidden"
  run "$CMD" --sidebar-toggle
  [ "$status" -eq 0 ]
  [ "$(grep -cx -- '---' "$TEST_TMPDIR/osa-calls")" -eq 1 ]
  grep -qxF '    perform action "csi:20;6~" on t' "$TEST_TMPDIR/osa-calls"
  [ ! -e "$HERDR_ISSUES_CACHE/sidebar.hidden" ]
}

@test "--sidebar-step は動いているサイドバーに合図し、サイドバーは上下の行のタブへ移る" {
  state "$(ws w1 app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta),$(tab w1:t3 gamma)" \
    "$(ag w1:t1 idle s1),$(ag w1:t2 idle s2),$(ag w1:t3 idle s3)"
  log_at s1 60; log_at s2 120; log_at s3 180
  # Down from alpha is beta; up from beta is alpha; up from alpha wraps to gamma.
  # (The tab line is in reverse video too, so the calls show the cursor.)
  HERDR_ISSUES_SIDEBAR=1 run board 24 34 wait:gamma \
    "exec:$CMD --sidebar-step down" "exec:sleep 0.4" \
    "exec:$CMD --sidebar-step up" "exec:sleep 0.4" \
    "exec:$CMD --sidebar-step up" "exec:sleep 0.4"
  [ "$(cat "$TEST_TMPDIR/calls")" = "$(printf 'agent focus w1:ps2\nagent focus w1:ps1\nagent focus w1:ps3')" ]
}

@test "--sidebar-step はサイドバーが無ければ何もせず 0 で終わり、上下以外は使い方を出す" {
  run "$CMD" --sidebar-step up
  [ "$status" -eq 0 ]
  [ ! -e "$TEST_TMPDIR/calls" ]
  run --separate-stderr "$CMD" --sidebar-step left
  [ "$status" -eq 2 ]
  run --separate-stderr "$CMD" --sidebar-step
  [ "$status" -eq 2 ]
}

@test "--json の repos は、行に関わる会話のリポジトリを全部出し、不明なものは null にする" {
  repo ra o/a
  repo rb o/b
  mkdir -p "$TEST_TMPDIR/plain"
  state "$(ws w1 🤖app)" "$(tab w1:t1 alpha),$(tab w1:t2 beta)" \
    "$(ag w1:t1 idle s1 "$TEST_TMPDIR/ra"),$(ag w1:t1 idle s2 "$TEST_TMPDIR/rb"),$(ag w1:t2 idle s3 "$TEST_TMPDIR/ra"),$(ag w1:t2 idle s4 "$TEST_TMPDIR/plain")"
  log_at s1 600
  log_at s2 60
  log_at s3 600
  log_at s4 60
  run "$CMD" --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq -c '[.[].repos] | sort')" = '[["o/a",null],["o/a","o/b"]]' ]
}
