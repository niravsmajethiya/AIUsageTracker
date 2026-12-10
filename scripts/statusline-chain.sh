#!/bin/bash
# Claude Code status line wrapper, installed only with TBL_CHAIN_STATUSLINE=1.
# Sends the status line input to touchbar-ai-monitor (limits for the Touch Bar) and to the
# status line command you had before, whose output Claude Code keeps showing.
#   statusline-chain.sh <node>
input=$(cat)
DIR="$(cd "$(dirname "$0")" && pwd)"
printf '%s' "$input" | "$1" "$DIR/claude-statusline.mjs" >/dev/null 2>&1 &
ORIG_FILE="$DIR/../statusline-original.txt"
[ -s "$ORIG_FILE" ] && printf '%s' "$input" | /bin/bash -c "$(cat "$ORIG_FILE")"
