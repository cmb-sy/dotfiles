#!/usr/bin/env bats
# いまの会話を、同じ名前の新しい herdr タブで開き直す。偽の herdr・brew と、claude という名前の使い捨てのプロセスだけで検査する。

load "helpers/common"
bats_require_minimum_version 1.5.0

SAY='新しいタブで開き直した。途中の作業があれば続け、無ければ何もせず次の指示を待って。'

# The fakes are made once: macOS spends 0.2 s on the first run of a new script.
setup_file() {
  cat > "$BATS_FILE_TMPDIR/herdr" <<'STUB'
#!/bin/bash
# Keeps tabs, panes and processes in $FAKE/state. Every call that is not a
# query goes to $FAKE/calls: one line each, every argument in its own <>.
cd "$FAKE" || exit 1
edit() { jq "$@" state > state.new && mv state.new state; }
# The files hang, fail, garble and late name the call to spoil by its first
# words; late does what was asked and then never answers.
spoiled() {
  local call
  [ -s "$1" ] && read -r call < "$1" && [[ "$2 " == "$call "* ]]
}

if spoiled hang "$*"; then exec sleep 20; fi
case "$1 $2" in
  "agent get" | "tab list" | "pane list" | "pane process-info") ;;
  *) { printf '<%s>' "$@"; echo; } >> calls ;;
esac
if [ "$1 $2" = "tab list" ] && [ -e lose-list-after-close ] && [ -e at-close/working ]; then echo oops; exit 0; fi
if spoiled fail "$*"; then echo "fake herdr refuses $1 $2" >&2; exit 1; fi
if spoiled garble "$*"; then echo oops; exit 0; fi

case "$1 $2" in
  "agent get")
    # Working for as many queries as the file says, idle after that.
    read -r left < working
    status=idle
    # A blip: idle once, then working again for as many queries as it says.
    if [ "$left" -eq 0 ] && [ -s blip ]; then mv blip working; echo blip >> blipped
    elif [ "$left" -gt 0 ]; then status=working; echo $((left - 1)) > working; fi
    jq -ce --arg p "$3" --arg s "$status" \
      '{result: {agent: (.panes[] | select(.pane_id == $p) | .agent_status = $s)}}' state ;;
  "tab list") jq -c '{result: {tabs}}' state ;;
  "pane list") jq -c '{result: {panes}}' state ;;
  "pane process-info") jq -c '{result: {process_info: {foreground_processes: .procs}}}' state ;;
  "tab create")
    while [ $# -gt 0 ]; do
      [ "$1" != --label ] || label="$2"
      shift
    done
    edit --arg l "$label" '.tabs += [{tab_id: "w1:t9", label: $l}] | .panes += [{pane_id: "w1:p9", tab_id: "w1:t9"}]'
    if [ -e meanwhile ]; then . ./meanwhile; fi
    if [ -e no-tab-id ]; then echo '{"result": {"root_pane": {"pane_id": "w1:p9"}}}'; exit; fi
    echo '{"result": {"tab": {"tab_id": "w1:t9"}, "root_pane": {"pane_id": "w1:p9"}}}' ;;
  "tab focus") ;;
  "tab rename") edit --arg t "$3" --arg l "$4" '(.tabs[] | select(.tab_id == $t)).label = $l' ;;
  "tab close")
    cp working log at-close/
    edit --arg t "$3" 'if any(.tabs[]; .tab_id == $t)
      then del(.tabs[], .panes[] | select(.tab_id == $t)) else error("no tab \($t)") end' || exit 1
    # A closed terminal hangs up on what runs in it.
    if [ "$3" = w1:t1 ]; then kill -HUP -- $(< hangup); fi ;;
  "pane run")
    case "$(ps -o stat= -p "$(< old)")" in '' | Z*) echo gone ;; *) echo alive ;; esac > old.at-run
    printf '%s' "$4" > typed ;;
esac
if spoiled late "$*"; then exec sleep 20; fi
STUB
  chmod +x "$BATS_FILE_TMPDIR/herdr"

  cat > "$BATS_FILE_TMPDIR/brew" <<'STUB'
#!/bin/bash
# As brew does, exits with 1 when it has something to report.
echo "$HOMEBREW_NO_AUTO_UPDATE $*" >> "$FAKE/brew-calls"
if [ -e "$FAKE/brew-hangs" ]; then sleep 5; fi
if [ -s "$FAKE/outdated" ]; then cat "$FAKE/outdated"; exit 1; fi
STUB
  chmod +x "$BATS_FILE_TMPDIR/brew"
}

setup() {
  make_tmpdir
  T="$TEST_TMPDIR"
  CMD="$BATS_TEST_DIRNAME/../bin/herdr-reopen-session"
  SID="$(uuidgen | tr A-F a-f)"
  mkdir "$T/work" "$T/at-close"

  export FAKE="$T" HOME="$T" PATH="$BATS_FILE_TMPDIR:$PATH"
  export HERDR_BIN="$BATS_FILE_TMPDIR/herdr" BREW_BIN="$BATS_FILE_TMPDIR/brew"
  # Not even a bug in the script may reach the real herdr.
  export HERDR_SOCKET_PATH="$T/no.sock"
  export HERDR_PANE_ID="w1:p1" CLAUDE_CODE_SESSION_ID="$SID" CLAUDE_CONFIG_DIR="$T/.claude-work"
  export HERDR_REOPEN_LOG="$T/log" HERDR_REOPEN_WAIT=0 HERDR_REOPEN_EXIT_WAIT=1
  echo 0 > "$T/working"

  # Decoys: the permission flag in another process and inside a prompt.
  old_claude
  cat > "$T/state" <<STATE
{"tabs": [{"tab_id": "w1:t1", "label": "#1 題"}, {"tab_id": "w1:t2", "label": "別の作業"}],
 "panes": [
   {"pane_id": "w1:p1", "tab_id": "w1:t1", "workspace_id": "w1", "agent": "claude", "focused": true,
    "agent_session": {"value": "$SID"}},
   {"pane_id": "w1:p2", "tab_id": "w1:t2", "workspace_id": "w1", "agent": "claude", "focused": false}],
 "procs": [
   {"pid": 999999, "name": "node", "argv": ["node", "--dangerously-skip-permissions"]},
   {"pid": $(< "$T/old"), "name": "claude", "argv": ["claude", "--effort", "low", "--dangerously-skip-permissions とは"]}]}
STATE
  # Decoys: the model of a subagent and of an error notice, a line cut short.
  filed_under "$T/work"
  record "$T/work" claude-sonnet-4-5
  record "$T/work" claude-opus-5-6
  record "$T/work" claude-haiku-4-5 true
  record "$T/work" '<synthetic>'
  printf '{"cwd":"%s","message":{"mod' "$T/work" >> "$TX"
}

# Only what this test started: its random id is in the detached half's
# arguments, and hangup holds the throwaway processes.
teardown() {
  if [ -n "${SID:-}" ]; then pkill -9 -f -- "--finish.*$SID" || true; fi
  if [ -s "$TEST_TMPDIR/hangup" ]; then kill -9 -- $(< "$TEST_TMPDIR/hangup") 2> /dev/null || true; fi
  rm -rf "$TEST_TMPDIR"
}

# old_claude [bash code]: the claude of the old pane, a throwaway process of
# that name. The code runs first, to set what a signal does to it.
old_claude() {
  (exec -a claude bash -c "${1:-:}; while :; do sleep 0.1; done") 3>&- &
  echo $! > "$T/old"
  cp "$T/old" "$T/hangup"
}

# Put another one, with this bash code, in its place.
replace_old_claude() {
  kill -9 "$(< "$T/old")"
  old_claude "$1"
  state --argjson p "$(< "$T/old")" '(.procs[] | select(.name == "claude")).pid = $p'
}

# filed_under <dir>: start an empty transcript for a conversation begun there.
filed_under() {
  TX="$T/.claude-work/projects/${1//[^A-Za-z0-9]/-}/$SID.jsonl"
  mkdir -p "${TX%/*}"
  : > "$TX"
}

# record <cwd> <model> [isSidechain]: one line of the transcript.
record() {
  printf '{"type":"assistant","isSidechain":%s,"cwd":"%s","message":{"role":"assistant","model":"%s"}}\n' \
    "${3:-false}" "$1" "$2" >> "$TX"
}

# state <jq arguments>: change what the fake herdr holds.
state() { jq "$@" "$T/state" > "$T/state.new" && mv "$T/state.new" "$T/state"; }

# meanwhile <bash code>: what happens while the detached half waits. The fake
# herdr runs it as soon as it has made the new tab.
meanwhile() { printf '%s\n' "$1" >> "$T/meanwhile"; }

# Run the command, then wait for its detached half to end.
reopen() {
  run --separate-stderr "$CMD" "$@"
  settle
}

settle() {
  local i
  for i in $(seq 1 250); do
    pgrep -f -- "--finish.*$SID" > /dev/null || return 0
    sleep 0.02
  done
  echo "the detached half is still running"
  return 1
}

# refused <words>: the command ends with 1 and one line of reason that holds
# the words, and has changed nothing.
refused() {
  run --separate-stderr "$CMD"
  echo "status $status: $stderr"
  [ "$status" -eq 1 ] || return 1
  [ "$(printf '%s\n' "$stderr" | grep -c .)" -eq 1 ] || return 1
  printf '%s' "$stderr" | grep -qF -- "$1" || return 1
  if [ -e "$T/calls" ]; then cat "$T/calls"; return 1; fi
  if pgrep -f -- "--finish.*$SID"; then return 1; fi
}

# The calls that changed something, two words each. Bringing a tab to the front
# changes nothing and has a test of its own.
order() { sed -E '/^<tab><focus>/d; s/^<([^>]*)><([^>]*)>.*/\1 \2/' "$T/calls" | paste -s -d, -; }

# as_args <command>: the arguments a shell makes of it.
as_args() {
  claude-work() { printf '<%s>' claude-work "$@"; }
  claude-private() { printf '<%s>' claude-private "$@"; }
  (cd "$T/work" && eval "$1")
}

# What was typed into the new pane.
typed() { as_args "$(< "$T/typed")"; }

# planned [arguments]: the command --dry-run says would be typed there.
planned() {
  run --separate-stderr "$CMD" --dry-run "$@"
  [ "$status" -eq 0 ] || { echo "$stderr" >&2; return 1; }
  as_args "$(printf '%s\n' "$output" | sed -n 's/^起動コマンド: //p')"
}

@test "新しいタブを作り、元のタブを消し、それから会話を再開する" {
  reopen
  [ "$status" -eq 0 ]
  [ "$(order)" = "tab create,tab close,pane run" ]
  grep -qxF "<tab><create><--workspace><w1><--cwd><$T/work><--label><#1 題><--no-focus>" "$T/calls"
  grep -qxF '<tab><close><w1:t1>' "$T/calls"
  grep -qF '<pane><run><w1:p9><' "$T/calls"
  [ "$(typed)" = "<claude-work><--permission-mode><manual><--resume><$SID><--model><opus><--system-prompt-snapshot><off><$SAY>" ]
}

@test "利用者が別のタブにいるときは、新しいタブへ画面を移さない" {
  state '.panes[0].focused = false'
  reopen
  grep -qF '<--no-focus>' "$T/calls"
  n=$(grep -cE '<--focus>|<tab><focus>' "$T/calls") || n=0
  [ "$n" -eq 0 ]
}

@test "新しいタブは裏で作り、元のタブを消す直前に前へ出す" {
  reopen
  [ "$(sed -n 2p "$T/calls")" = '<tab><focus><w1:t9>' ]
  [ "$(sed -n 3p "$T/calls")" = '<tab><close><w1:t1>' ]
}

@test "ペインの会話が、呼んだ会話と違えば、何も変えずに止まる" {
  state '.panes[0].agent_session.value = "another-conversation"'
  refused 'と違う'
}

@test "待っている間に新しいタブで別の Claude が動き始めたら、どちらのタブも残してやめる" {
  meanwhile "edit '(.panes[] | select(.pane_id == \"w1:p9\")).agent = \"claude\"'"
  reopen
  left_alone
  [ "$(order)" = "tab create" ]
}

@test "待っている間に元のペインが別のタブへ移されたら、元のタブを残してやめる" {
  meanwhile "edit '.panes[0].tab_id = \"w1:t2\"'"
  reopen
  left_alone
  n=$(grep -cxF '<tab><close><w1:t1>' "$T/calls") || n=0
  [ "$n" -eq 0 ]
}

@test "元のタブが閉じたかを確かめられなくても、新しいタブは消さずに再開する" {
  export HERDR_REOPEN_TIMEOUT=1
  echo 'tab close w1:t1' > "$T/late"
  touch "$T/lose-list-after-close"
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "印の絵文字・番号・空白を含む長い名前も、引数 1 つで一字も変えずに渡す" {
  name='🟢#12  とても長い名前を 一字も切らずに 新しいタブへ渡す確認 '
  state --arg l "$name" '.tabs[0].label = $l'
  reopen
  [ "$status" -eq 0 ]
  grep -qF "<--label><$name><--no-focus>" "$T/calls"
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "権限の確認を省く指定は、元の claude に付いていて、いまも有効なら付ける" {
  state '(.procs[] | select(.name == "claude")).argv += ["--dangerously-skip-permissions"]'
  # The first line break ends the line cut short in setup.
  printf '\n%s\n' '{"permissionMode":"bypassPermissions"}' >> "$TX"
  [ "$(planned)" = "<claude-work><--dangerously-skip-permissions><--resume><$SID><--model><opus><--system-prompt-snapshot><off><$SAY>" ]
}

@test "確認を省いて起動しても、途中で変えた権限のほうを引き継ぐ" {
  state '(.procs[] | select(.name == "claude")).argv += ["--dangerously-skip-permissions"]'
  # Nothing recorded: ask, rather than skip.
  printf '\n' >> "$TX"
  planned | grep -qF '<claude-work><--permission-mode><manual><--resume>'
  echo '{"permissionMode":"bypassPermissions"}' >> "$TX"
  echo '{"permissionMode":"plan"}' >> "$TX"
  echo '{"permissionMode":"bypassPermissions","isSidechain":true}' >> "$TX"
  planned | grep -qF '<claude-work><--permission-mode><plan><--resume>'
  echo '{"permissionMode":"someday"}' >> "$TX"
  planned | grep -qF '<claude-work><--permission-mode><manual><--resume>'
}

@test "確認を省く指定なしで起動した会話は、記録が省く状態でも確認ありで開く" {
  printf '\n%s\n' '{"permissionMode":"bypassPermissions"}' >> "$TX"
  planned | grep -qF '<claude-work><--permission-mode><manual><--resume>'
}

@test "待っている間に権限を変えたら、変えた後の権限で開き直す" {
  state '(.procs[] | select(.name == "claude")).argv += ["--dangerously-skip-permissions"]'
  printf '\n%s\n' '{"permissionMode":"bypassPermissions"}' >> "$TX"
  meanwhile "echo '{\"permissionMode\":\"plan\"}' >> '$TX'"
  reopen
  typed | grep -qF '<claude-work><--permission-mode><plan><--resume>'
}

@test "引き継げない指定を付けて起動した会話は、開き直さない" {
  for option in --disallowedTools=Bash --strict-mcp-config --agent --append-system-prompt --settings; do
    state --arg o "$option" '(.procs[] | select(.name == "claude")).argv = ["claude", "--effort", "low", $o, "x"]'
    refused "${option%%=*}"
  done
}

@test "最後に答えたモデルが fable なら fable の最新で開く" {
  printf '\n' >> "$TX"
  record "$T/work" claude-fable-5-1
  planned | grep -qF '<--model><fable>'
}

@test "--model は記録より優先し、シェルに展開されない" {
  touch "$T/work/sonnet1"
  planned --model 'sonnet[1m]' | grep -qF '<--model><sonnet[1m]>'
}

@test "系列の分からないモデルなら --model を付けず、既定に任せる" {
  printf '\n' >> "$TX"
  record "$T/work" other-model-1
  [ "$(planned)" = "<claude-work><--permission-mode><manual><--resume><$SID><--system-prompt-snapshot><off><$SAY>" ]
}

@test "途中で別のフォルダへ移った会話も、記録の保存先のフォルダで開く" {
  filed_under "$T/work"
  record "$T/elsewhere" claude-opus-5-6
  record "$T/work" claude-opus-5-6
  record "$T/work/sub" claude-opus-5-6
  state --arg d "$T/elsewhere" '.panes[0].cwd = $d'
  reopen
  [ "$status" -eq 0 ]
  grep -qF "<--cwd><$T/work><" "$T/calls"
}

@test "会話 ID が環境に無ければ herdr に聞く" {
  unset CLAUDE_CODE_SESSION_ID
  planned | grep -qF "<--resume><$SID>"
}

@test "起動関数は ~/.claude の実体のアカウントで選ぶ" {
  mv "$T/.claude-work" "$T/.claude-private"
  ln -s .claude-private "$T/.claude"
  unset CLAUDE_CONFIG_DIR
  planned | grep -qF '<claude-private><--permission-mode><manual><--resume>'
}

@test "同じタブで別の Claude が動いていれば、何も変えずに止まる" {
  state '.panes += [{pane_id: "w1:p3", tab_id: "w1:t1", agent: "claude"}]'
  refused 'w1:p3'
}

@test "同じタブの残りがシェルだけなら進む" {
  state '.panes += [{pane_id: "w1:p3", tab_id: "w1:t1"}, {pane_id: "w1:p4", tab_id: "w1:t1", agent: null}]'
  reopen
  [ "$status" -eq 0 ]
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "会話の記録が 1 つに決まらなければ、何も変えずに止まる" {
  mkdir "$T/.claude-work/projects/-other"
  cp "$TX" "$T/.claude-work/projects/-other/"
  refused '2 件'
  rm "$TX" "$T/.claude-work/projects/-other/$SID.jsonl"
  refused '0 件'
}

@test "作業フォルダが消えているか記録から決まらなければ、何も変えずに止まる" {
  mv "$T/work" "$T/moved"
  refused "$T/work"
  filed_under "$T/work"
  record "$T/moved" claude-opus-5-6
  refused '作業フォルダ'
}

@test "会話 ID の形が違えば、何も変えずに止まる" {
  for id in '*' "../$SID" "${SID}0" "$SID"$'\n' "ABCDEF01${SID#????????}"; do
    export CLAUDE_CODE_SESSION_ID="$id"
    refused '会話 ID'
  done
}

@test "herdr の外や、知らないペインや、Claude の無いペインでは、何も変えずに止まる" {
  state '.procs |= map(select(.name != "claude"))'
  refused 'claude'
  export HERDR_PANE_ID="w9:p9"
  refused 'agent get'
  unset HERDR_PANE_ID
  refused 'HERDR_PANE_ID'
}

@test "知らない設定フォルダのアカウントでは、何も変えずに止まる" {
  mv "$T/.claude-work" "$T/.claude-other"
  export CLAUDE_CONFIG_DIR="$T/.claude-other"
  refused '.claude-other'
}

@test "herdr が返らないか読めない返事をしたら、時間を切って何も変えずに止まる" {
  echo 'tab list' > "$T/garble"
  refused 'tab list'
  export HERDR_REOPEN_TIMEOUT=0.3
  echo 'agent get' > "$T/hang"
  SECONDS=0
  refused 'agent get'
  [ "$SECONDS" -lt 10 ]
}

@test "タブを作れないか、作れたか分からなければ 1 を返し、元のタブは消さない" {
  echo 'tab create' > "$T/fail"
  reopen
  [ "$status" -eq 1 ]
  printf '%s' "$stderr" | grep -qF 'tab create'
  mv "$T/fail" "$T/garble"
  reopen
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$stderr" | grep -c .)" -eq 1 ]
  printf '%s' "$stderr" | grep -qF '空のタブ'
  [ "$(order)" = "tab create,tab create" ]
}

@test "秒数の指定が数でなければ、何も変えずに止まる" {
  for bad in soon -1 nan '1 2'; do
    export HERDR_REOPEN_WAIT="$bad"
    refused 'HERDR_REOPEN_WAIT'
  done
}

@test "使い方の誤りは 2 で終わり、何も変えない" {
  usage() {
    run "$CMD" "$@"
    [ "$status" -eq 2 ] || { echo "status $status for: $*"; return 1; }
    [ ! -e "$T/calls" ]
  }
  usage --bogus
  usage extra
  usage --mod opus
  usage --model
  usage --model ''
  usage --model 'opus; touch pwned'
  usage --model $'opus\n'
}

@test "返答の途中なら、終わってから元のタブを消す" {
  export HERDR_REOPEN_WAIT=20
  echo 2 > "$T/working"
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(< "$T/at-close/working")" -eq 0 ]
}

@test "一瞬だけ止まって見えても、また動き出したら終わるまで待つ" {
  export HERDR_REOPEN_WAIT=20
  # The command itself reads the state once before the wait starts.
  echo 2 > "$T/working"
  echo 2 > "$T/blip"
  reopen
  [ -s "$T/blipped" ]
  [ "$(< "$T/at-close/working")" -eq 0 ]
}

@test "返答が終わらなくても、待ち時間を過ぎたら元のタブを消して再開する" {
  export HERDR_REOPEN_WAIT=1
  echo 999 > "$T/working"
  run --separate-stderr "$CMD"
  [ "$status" -eq 0 ]
  # It came back before the tab closes; the answer cannot end while it runs.
  [ "$(order)" = "tab create" ]
  settle
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(< "$T/at-close/working")" -gt 0 ]
}

# left_alone: the old tab was never closed, its claude still runs, and nothing
# was started anywhere else.
left_alone() {
  n=$(jq '[.tabs[] | select(.tab_id == "w1:t1")] | length' "$T/state")
  [ "$n" -eq 1 ] || { echo "the old tab is gone"; return 1; }
  kill -0 "$(< "$T/old")" || return 1
  [ ! -e "$T/typed" ] || { echo "typed: $(< "$T/typed")"; return 1; }
}

# how_it_ended: the exit status of the old claude.
how_it_ended() {
  local code=0
  wait "$(< "$T/old")" || code=$?
  echo "$code"
}

@test "元の claude が自分で終わるのを待ってから、会話を再開する" {
  export HERDR_REOPEN_EXIT_WAIT=5
  replace_old_claude 'trap "sleep 0.3; exit 7" HUP'
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(< "$T/old.at-run")" = gone ]
  how_it_ended > "$T/code"
  [ "$(< "$T/code")" -eq 7 ]
}

@test "タブを消しても残る元の claude は、SIGTERM で終わらせてから再開する" {
  export HERDR_REOPEN_EXIT_WAIT=0.6
  replace_old_claude 'trap "" HUP'
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(< "$T/old.at-run")" = gone ]
  how_it_ended > "$T/code"
  [ "$(< "$T/code")" -eq 143 ]
}

@test "SIGTERM でも残る元の claude は、SIGKILL で終わらせてから再開する" {
  export HERDR_REOPEN_EXIT_WAIT=0.6
  replace_old_claude 'trap "" HUP TERM'
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(< "$T/old.at-run")" = gone ]
  how_it_ended > "$T/code"
  [ "$(< "$T/code")" -eq 137 ]
}

@test "元の pid が別のプログラムのものになっていたら、終わらせずに進む" {
  export HERDR_REOPEN_EXIT_WAIT=5
  replace_old_claude 'trap "exec sleep 30" HUP'
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
  [ "$(ps -o comm= -p "$(< "$T/old")")" = sleep ]
}

@test "元のタブと一緒に呼び出し元のプロセスが消えても、後始末は最後まで動く" {
  export HERDR_REOPEN_WAIT=1
  echo 999 > "$T/working"
  # The command runs in a process group of its own, which goes with the tab.
  set -m
  bash -c '"$1" > "$2" 2>&1; exec sleep 30' _ "$CMD" "$T/out" 3>&- &
  set +m
  echo "-$! $(< "$T/old")" > "$T/hangup"
  for i in $(seq 1 100); do
    ! grep -qF '<tab><close>' "$T/calls" 2> /dev/null || break
    sleep 0.1
  done
  settle
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "開き直すコマンドを知らせ、元のタブを消す前にログにも残す" {
  dir="$T/a'; touch pwned; '"
  mkdir "$dir"
  rm "$TX"
  filed_under "$dir"
  record "$dir" claude-opus-5-6
  reopen
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -F '#1 題' | grep -qF 'w1:p9'
  printf '%s\n' "$output" | grep -qF "$T/log"
  by_hand="$(printf '%s\n' "$output" | sed -n 's/^開き直すコマンド: //p')"
  claude-work() { printf '%s %s' "$PWD" "$*"; }
  [ "$(cd "$T/work" && eval "$by_hand")" = "$dir --permission-mode manual --resume $SID --model opus --system-prompt-snapshot off $SAY" ]
  [ -z "$(find "$T" -name pwned)" ]
  grep -qF -- "$by_hand" "$T/at-close/log"
}

@test "待っている間に元の名前が変わったら、新しいタブも同じ名前にする" {
  name='📤#12  変わった後の長い名前も 一字も切らずに 新しいタブへ合わせる '
  meanwhile "edit '.tabs[0].label = \"$name\"'"
  reopen
  [ "$(order)" = "tab create,tab rename,tab close,pane run" ]
  grep -qxF "<tab><rename><w1:t9><$name>" "$T/calls"
}

@test "作ったタブの名前が元と違っていたら、元の名前に合わせる" {
  meanwhile "edit '(.tabs[] | select(.tab_id == \"w1:t9\")).label = \"#1\"'"
  reopen
  [ "$(order)" = "tab create,tab rename,tab close,pane run" ]
  grep -qxF '<tab><rename><w1:t9><#1 題>' "$T/calls"
}

@test "名前を合わせられなくても開き直しは続け、ログに残す" {
  meanwhile "edit '.tabs[0].label = \"変わった名前\"'"
  echo 'tab rename' > "$T/fail"
  reopen
  [ "$(order)" = "tab create,tab rename,tab close,pane run" ]
  grep -qF 'tab rename' "$T/log"
}

@test "作ったタブの番号が返事に無ければ、ペインから引く" {
  touch "$T/no-tab-id"
  meanwhile "edit '.tabs[0].label = \"変わった名前\"'"
  reopen
  grep -qxF '<tab><rename><w1:t9><変わった名前>' "$T/calls"
}

@test "後始末の処理を起動できなければ、作ったタブを消して 1 を返す" {
  # Run by a link that goes away. It leads to the interpreter itself, since a
  # python3 that only hands over to another one would survive that.
  mkdir "$T/bin"
  ln -s "$(python3 -I -c 'import sys; print(sys.executable)')" "$T/bin/python3"
  PATH="$T/bin:$PATH"
  meanwhile 'rm bin/python3'
  reopen
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  left_alone
  [ "$(order)" = "tab create,tab close" ]
  grep -qxF '<tab><close><w1:t9>' "$T/calls"
}

@test "待っている間に同じタブで別の Claude が動き始めたら、元のタブを残してやめる" {
  meanwhile "edit '.panes += [{pane_id: \"w1:p3\", tab_id: \"w1:t1\", agent: \"claude\"}]'"
  reopen
  left_alone
  [ "$(order)" = "tab create,tab close" ]
  grep -qxF '<tab><close><w1:t9>' "$T/calls"
  grep -qF 'w1:p3' "$T/log"
}

@test "待っている間に新しいタブが閉じられたら、元のタブを残してやめる" {
  meanwhile "edit 'del(.tabs[], .panes[] | select(.tab_id == \"w1:t9\"))'"
  reopen
  left_alone
  n=$(grep -cxF '<tab><close><w1:t1>' "$T/calls") || n=0
  [ "$n" -eq 0 ]
}

@test "消す前に herdr の返事が読めなくなったら、元のタブを残してやめる" {
  meanwhile "echo 'tab list' > garble"
  reopen
  left_alone
  [ "$(order)" = "tab create,tab close" ]
  grep -qxF '<tab><close><w1:t9>' "$T/calls"
}

@test "元のタブを消せなければ、作ったタブを消してやめる" {
  echo 'tab close w1:t1' > "$T/fail"
  reopen
  left_alone
  [ "$(order)" = "tab create,tab close,tab close" ]
  [ "$(tail -n 1 "$T/calls")" = '<tab><close><w1:t9>' ]
}

@test "元のタブが消えたのに返事だけ返らなければ、そのまま再開する" {
  export HERDR_REOPEN_TIMEOUT=1
  echo 'tab close w1:t1' > "$T/late"
  reopen
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "待っている間に利用者が元のタブを閉じても、新しいタブで再開する" {
  export HERDR_REOPEN_WAIT=1
  meanwhile "edit 'del(.tabs[], .panes[] | select(.tab_id == \"w1:t1\"))'"
  meanwhile 'kill -HUP "$(< old)"'
  reopen
  [ "$(order)" = "tab create,pane run" ]
}

@test "タブ名にシェルの文が入っていても実行されない" {
  name="'; touch pwned; '\$(touch pwned)"
  state --arg l "$name" '.tabs[0].label = $l'
  reopen
  [ "$status" -eq 0 ]
  grep -qF "<--label><$name><--no-focus>" "$T/calls"
  typed | grep -qF "<--resume><$SID>"
  [ -z "$(find "$T" -name pwned)" ]
}

@test "--dry-run は決まった値と起動コマンドを出し、何も変えない" {
  reopen --dry-run
  [ "$status" -eq 0 ]
  left_alone
  [ ! -e "$T/calls" ]
  [ ! -e "$T/log" ]
  printf '%s\n' "$output" | grep -qF '#1 題'
  printf '%s\n' "$output" | grep -qF "$T/work"
  plan="$(printf '%s\n' "$output" | sed -n 's/^起動コマンド: //p')"
  reopen
  [ "$(< "$T/typed")" = "$plan" ]
}

@test "開き直している途中にもう一度呼んでも、2 つ目は始めない" {
  export HERDR_REOPEN_WAIT=1
  echo 999 > "$T/working"
  run --separate-stderr "$CMD"
  [ "$status" -eq 0 ]
  reopen
  [ "$status" -eq 1 ]
  [ -n "$stderr" ]
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "ログの置き場所が無ければ作り、作れなければ何も変えずに止まる" {
  export HERDR_REOPEN_LOG="$T/state/log"
  refused "$T/state"
  unset HERDR_REOPEN_LOG
  reopen
  [ "$status" -eq 0 ]
  grep -qF -- "--resume $SID" "$T/.cache/herdr-reopen-session.log"
}

@test "herdr の新しい版があれば、更新のしかたを添えて知らせる" {
  echo 'herdr (0.7.3) < 0.9.5' > "$T/outdated"
  reopen
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qxF 'herdr の新しい版あり: herdr (0.7.3) < 0.9.5（更新: brew upgrade herdr の後に herdr の再起動。全部のタブに影響する）'
  [ "$(< "$T/brew-calls")" = '1 outdated --verbose herdr' ]
}

@test "新しい版が無いか brew が使えなければ、何も言わずに開き直す" {
  export HERDR_REOPEN_TIMEOUT=1
  touch "$T/brew-hangs"
  SECONDS=0
  run --separate-stderr "$CMD"
  [ "$SECONDS" -lt 4 ]
  [ "$status" -eq 0 ]
  n=$(printf '%s\n' "$output" | grep -cF '新しい版') || n=0
  [ "$n" -eq 0 ]
  settle
  [ "$(order)" = "tab create,tab close,pane run" ]
}

@test "reopen-session の skill は、このスクリプトを呼ぶ" {
  skill="$REPO_DIR/claude/skills/reopen-session/SKILL.md"
  grep -qx 'name: reopen-session' "$skill"
  grep -qF '"$HOME/dotfiles/bin/herdr-reopen-session"' "$skill"
  [ -x "$REPO_DIR/bin/herdr-reopen-session" ]
}
