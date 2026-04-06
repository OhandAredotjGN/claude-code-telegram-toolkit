#!/usr/bin/env bash
# telegram-reply.sh — Send a Telegram message via Bot API
# Usage: ./telegram-reply.sh <chat_id> <message> [--keyboard '<json>']
# Or:    ./telegram-reply.sh <message> [--keyboard '<json>']  (uses default chat_id)
#
# --keyboard: JSON array of button objects for a single row, e.g.:
#   --keyboard '[{"text":"Approve","callback_data":"approve:WF-018"}]'
# Or a full inline_keyboard array of rows:
#   --keyboard '[[{"text":"Yes","callback_data":"yes"}],[{"text":"No","callback_data":"no"}]]'

set -euo pipefail

TOKEN=$(grep TELEGRAM_BOT_TOKEN ~/.claude/channels/telegram/.env | cut -d= -f2)
DEFAULT_CHAT_ID="${TELEGRAM_DEFAULT_CHAT_ID:-}"

KEYBOARD=""
POSITIONAL=()

# Parse arguments — extract --keyboard, collect positional args
while [ $# -gt 0 ]; do
  case "$1" in
    --keyboard)
      KEYBOARD="$2"
      shift 2
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

# Resolve positional args
if [ ${#POSITIONAL[@]} -eq 0 ]; then
  echo "Usage: telegram-reply.sh [chat_id] <message> [--keyboard '<json>']"
  exit 1
elif [ ${#POSITIONAL[@]} -eq 1 ]; then
  CHAT_ID="$DEFAULT_CHAT_ID"
  TEXT="${POSITIONAL[0]}"
else
  CHAT_ID="${POSITIONAL[0]}"
  TEXT="${POSITIONAL[1]}"
fi

if [ -z "$CHAT_ID" ]; then
  echo "Error: No chat_id provided and TELEGRAM_DEFAULT_CHAT_ID is not set"
  exit 1
fi

# Build payload
if [ -n "$KEYBOARD" ]; then
  # Detect if keyboard is already a nested array [[...]] or a flat array [...]
  FIRST_CHAR=$(echo "$KEYBOARD" | jq -r '.[0] | type' 2>/dev/null || echo "error")
  if [ "$FIRST_CHAR" = "array" ]; then
    INLINE_KEYBOARD="$KEYBOARD"
  else
    # Flat array of buttons — wrap in a single row
    INLINE_KEYBOARD="[${KEYBOARD}]"
  fi

  PAYLOAD=$(jq -n \
    --arg chat_id "$CHAT_ID" \
    --arg text "$TEXT" \
    --argjson keyboard "$INLINE_KEYBOARD" \
    '{chat_id: $chat_id, text: $text, parse_mode: "Markdown", reply_markup: {inline_keyboard: $keyboard}}')
else
  PAYLOAD=$(jq -n \
    --arg chat_id "$CHAT_ID" \
    --arg text "$TEXT" \
    '{chat_id: $chat_id, text: $text, parse_mode: "Markdown"}')
fi

curl -s -X POST "https://api.telegram.org/bot${TOKEN}/sendMessage" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD" \
  | jq -r 'if .ok then "Sent (msg_id: \(.result.message_id))" else "Failed: \(.description)" end'
