#!/usr/bin/env bash
# PostToolUse(Bash) フック: GitHub の状態（レビュー依頼・assignee・Status・issue の開閉）を変える gh コマンドの後に、
# dxp-sync でノートを更新し（--apply）、herdr-issues の一覧の札を替える（--summary）。
# GitHub には書かない。sync.py が無い環境では何もしない。
set -u
SYNC="${HOME}/develop/obsidian/.claude/skills/dxp-sync/sync.py"
[ -f "$SYNC" ] || exit 0

cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null)
[ -n "$cmd" ] || exit 0

pattern='gh +(pr +(ready|create|edit|close|reopen|merge)|issue +(close|reopen|edit|create)|project +item-(add|edit))'
echo "$cmd" | grep -qE "$pattern" || exit 0

if python3 "$SYNC" --apply >/dev/null 2>&1 && python3 "$SYNC" --summary >/dev/null 2>&1; then
  msg="dxp-sync: gh の状態変更の後に sync.py --apply と --summary を実行した"
else
  msg="dxp-sync: sync.py の実行に失敗した。手で sync.py --apply と --summary を実行する"
fi
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
