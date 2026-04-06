#!/usr/bin/env bash
# telegram-poll.sh — Poll for Telegram callback queries and route to handler
# Usage: ./telegram-poll.sh
# Runs in foreground, polls getUpdates every 2 seconds

set -euo pipefail

TOKEN=$(grep TELEGRAM_BOT_TOKEN ~/.claude/channels/telegram/.env | cut -d= -f2)
SCRIPTS_DIR="${CLAUDE_TELEGRAM_SCRIPTS_DIR:-$(cd "$(dirname "$0")" && pwd)}"
OFFSET_FILE="/tmp/telegram-poll-offset"

# Initialize offset from file or start fresh
if [ -f "$OFFSET_FILE" ]; then
  OFFSET=$(cat "$OFFSET_FILE")
else
  OFFSET=0
fi

echo "Telegram callback poller started (offset: ${OFFSET})"
echo "Press Ctrl+C to stop"

cleanup() {
  echo ""
  echo "Poller stopped (final offset: ${OFFSET})"
  exit 0
}
trap cleanup SIGINT SIGTERM

while true; do
  # Poll for updates — only callback_query updates, with 2s long polling timeout
  RESPONSE=$(curl -s -X POST "https://api.telegram.org/bot${TOKEN}/getUpdates" \
    -H "Content-Type: application/json" \
    -d "{\"offset\": ${OFFSET}, \"timeout\": 2, \"allowed_updates\": [\"callback_query\"]}")

  # Check if request succeeded
  OK=$(echo "$RESPONSE" | jq -r '.ok // false')
  if [ "$OK" != "true" ]; then
    echo "$(date +%H:%M:%S) API error: $(echo "$RESPONSE" | jq -r '.description // "unknown"')"
    sleep 5
    continue
  fi

  # Process each callback_query update
  UPDATES=$(echo "$RESPONSE" | jq -r '.result | length')

  if [ "$UPDATES" -gt 0 ]; then
    echo "$RESPONSE" | jq -c '.result[]' | while IFS= read -r update; do
      UPDATE_ID=$(echo "$update" | jq -r '.update_id')

      # Check if this is a callback_query
      HAS_CALLBACK=$(echo "$update" | jq -r '.callback_query // empty')
      if [ -n "$HAS_CALLBACK" ]; then
        CALLBACK_ID=$(echo "$update" | jq -r '.callback_query.id')
        CALLBACK_DATA=$(echo "$update" | jq -r '.callback_query.data')
        CB_CHAT_ID=$(echo "$update" | jq -r '.callback_query.message.chat.id')
        CB_MSG_ID=$(echo "$update" | jq -r '.callback_query.message.message_id')
        CB_USER=$(echo "$update" | jq -r '.callback_query.from.first_name // .callback_query.from.username // "unknown"')

        echo "$(date +%H:%M:%S) Callback from ${CB_USER}: ${CALLBACK_DATA}"

        # Route to handler
        "${SCRIPTS_DIR}/telegram-callback-handler.sh" \
          "$CALLBACK_ID" "$CALLBACK_DATA" "$CB_CHAT_ID" "$CB_MSG_ID" \
          || echo "$(date +%H:%M:%S) Handler error for ${CALLBACK_DATA}"
      fi

      # Update offset to acknowledge this update
      NEW_OFFSET=$((UPDATE_ID + 1))
      echo "$NEW_OFFSET" > "$OFFSET_FILE"
    done

    # Re-read offset after the while loop (subshell writes to file)
    OFFSET=$(cat "$OFFSET_FILE")
  fi

  # Short sleep between polls (long polling timeout handles most of the wait)
  sleep 1
done
