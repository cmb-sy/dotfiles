#!/bin/bash
# Bell + macOS notification for one message.
set -euo pipefail

MESSAGE="${1:-Claude Code}"
TITLE="Claude Code"

# osascript takes one AppleScript string, so quotes in the message must escape.
escaped="${MESSAGE//\\/\\\\}"
escaped="${escaped//\"/\\\"}"

printf '\a' > /dev/tty 2>/dev/null || true
osascript -e "display notification \"${escaped}\" with title \"${TITLE}\"" \
  >/dev/null 2>&1 || true
