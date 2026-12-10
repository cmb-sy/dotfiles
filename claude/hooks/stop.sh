#!/bin/bash

CONFIG_DIR="$HOME/.config/claude-stats"

INPUT=$(cat)

# A normal stop means the session recovered: reset the auto-continue
# counter used by stop-failure-handler.sh (per-pane).
if [ -n "$HERDR_PANE_ID" ]; then
  rm -f "$HOME/.claude/stop-failure-continue-${HERDR_PANE_ID//[^A-Za-z0-9_-]/_}.count" 2>/dev/null
fi

# --- Record latest transcript_path to the voice-out state file ---
# Resolve jq via PATH first (a hardcoded absolute path fails silently on Intel Macs / other environments)
JQ="$(command -v jq || true)"
[ -x "$JQ" ] || JQ=/opt/homebrew/bin/jq
[ -x "$JQ" ] || JQ=/usr/local/bin/jq
if [ -x "$JQ" ]; then
  mkdir -p "$HOME/.cache" 2>/dev/null
  printf '%s' "$INPUT" | "$JQ" -r '.transcript_path // empty' \
    > "$HOME/.cache/claude-tts.last-transcript" 2>/dev/null
fi

# --- Silent macOS notification: the reply finished ---
# Title is the session's folder, body the first line of the reply (the status
# tag). No sound: display notification is silent unless "sound name" is given.
if [ -x "$JQ" ] && [ "${CLAUDE_DONE_NOTIFY:-1}" != 0 ]; then
  title="$(printf '%s' "$INPUT" | "$JQ" -r '.cwd // empty' 2>/dev/null)"
  title="Claude Code: ${title##*/}"
  body="$(printf '%s' "$INPUT" | "$JQ" -r '.last_assistant_message // empty' 2>/dev/null \
    | tr -d '`' | awk 'NF { print; exit }' | cut -c1-120)"
  [ -n "$body" ] || body="応答が終わった"
  # osascript takes one AppleScript string, so quotes must be escaped.
  esc() { local s="${1//\\/\\\\}"; printf '%s' "${s//\"/\\\"}"; }
  # The sound is on while bin/claude-notify-sound's flag exists (Ctrl+Cmd+S).
  sound=""
  [ -e "${CLAUDE_NOTIFY_SOUND_FLAG:-$HOME/.local/state/claude/notify-sound}" ] && sound=' sound name "Glass"'
  osascript -e "display notification \"$(esc "$body")\" with title \"$(esc "$title")\"$sound" \
    >/dev/null 2>&1 </dev/null &
fi

# --- claude-stats collector ---
[ -f "$CONFIG_DIR/project-path" ] || exit 0
[ -f "$CONFIG_DIR/env" ] || exit 0

set -a
source "$CONFIG_DIR/env"
set +a

printf '%s' "$INPUT" | (cd "$(cat "$CONFIG_DIR/project-path")" && exec uv run python collector.py)
