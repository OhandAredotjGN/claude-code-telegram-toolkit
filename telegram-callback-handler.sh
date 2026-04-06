#!/usr/bin/env bash
# telegram-callback-handler.sh — Process inline keyboard callback queries
# Called by telegram-poll.sh when a button is pressed
# Usage: ./telegram-callback-handler.sh <callback_query_id> <callback_data> <chat_id> <message_id>

set -euo pipefail

TOKEN=$(grep TELEGRAM_BOT_TOKEN ~/.claude/channels/telegram/.env | cut -d= -f2)
TASKS_DIR="${CLAUDE_TASKS_DIR:-.claude/tasks}"
SCRIPTS_DIR="${CLAUDE_TELEGRAM_SCRIPTS_DIR:-$(cd "$(dirname "$0")" && pwd)}"

if [ $# -lt 4 ]; then
  echo "Usage: telegram-callback-handler.sh <callback_query_id> <callback_data> <chat_id> <message_id>"
  exit 1
fi

CALLBACK_ID="$1"
CALLBACK_DATA="$2"
CHAT_ID="$3"
MESSAGE_ID="$4"

# Answer the callback query immediately (dismisses loading spinner)
answer_callback() {
  local text="${1:-}"
  curl -s -X POST "https://api.telegram.org/bot${TOKEN}/answerCallbackQuery" \
    -H "Content-Type: application/json" \
    -d "{\"callback_query_id\": \"${CALLBACK_ID}\", \"text\": $(echo "$text" | jq -Rs .)}" > /dev/null
}

# Edit the original message text
edit_message() {
  local text="$1"
  local keyboard="${2:-}"

  if [ -n "$keyboard" ] && [ "$keyboard" != "[]" ]; then
    PAYLOAD=$(jq -n \
      --arg chat_id "$CHAT_ID" \
      --arg message_id "$MESSAGE_ID" \
      --arg text "$text" \
      --argjson keyboard "$keyboard" \
      '{chat_id: $chat_id, message_id: ($message_id | tonumber), text: $text, parse_mode: "Markdown", reply_markup: {inline_keyboard: $keyboard}}')
  else
    # Remove keyboard entirely
    PAYLOAD=$(jq -n \
      --arg chat_id "$CHAT_ID" \
      --arg message_id "$MESSAGE_ID" \
      --arg text "$text" \
      '{chat_id: $chat_id, message_id: ($message_id | tonumber), text: $text, parse_mode: "Markdown"}')
  fi

  curl -s -X POST "https://api.telegram.org/bot${TOKEN}/editMessageText" \
    -H "Content-Type: application/json" \
    -d "$PAYLOAD" > /dev/null
}

# Handle board navigation callbacks (board:filter)
if [[ "$CALLBACK_DATA" == board:* ]]; then
  FILTER="${CALLBACK_DATA#board:}"
  answer_callback "Loading ${FILTER} view..."

  # Re-send the board summary as a new message (editing inline keyboards with
  # complex content is fragile; a fresh message is more reliable)
  "${SCRIPTS_DIR}/telegram-board-summary.sh" "$CHAT_ID" "$FILTER"
  exit 0
fi

# Handle task action callbacks (action:team:task_id)
IFS=':' read -r ACTION TEAM TASK_ID <<< "$CALLBACK_DATA"

BOARD_FILE="${TASKS_DIR}/${TEAM}.md"

if [ ! -f "$BOARD_FILE" ]; then
  answer_callback "Error: Board not found for ${TEAM}"
  exit 1
fi

# Verify task exists
ROW=$(grep "^| *${TASK_ID} *|" "$BOARD_FILE" || true)
if [ -z "$ROW" ]; then
  answer_callback "Error: Task ${TASK_ID} not found"
  exit 1
fi

# Get current status
CURRENT_STATUS=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $4); print $4}')
TODAY=$(date +%Y-%m-%d)

# Determine new status based on action
case "$ACTION" in
  approve)
    NEW_STATUS="approved"
    TOAST="Approved ${TASK_ID}"
    ;;
  reject)
    NEW_STATUS="rejected"
    TOAST="Rejected ${TASK_ID}"
    ;;
  start)
    NEW_STATUS="in-progress"
    TOAST="Started ${TASK_ID}"
    ;;
  done)
    NEW_STATUS="done"
    TOAST="Marked ${TASK_ID} done"
    ;;
  block)
    NEW_STATUS="blocked"
    TOAST="Blocked ${TASK_ID}"
    ;;
  unblock)
    NEW_STATUS="queued"
    TOAST="Unblocked ${TASK_ID} (set to queued)"
    ;;
  *)
    answer_callback "Unknown action: ${ACTION}"
    exit 1
    ;;
esac

# Update the task board file — replace the status field and update date
# The table format is: | ID | Task | Status | Gate | Assigned | Notes | Updated |
# We need to replace field 4 (Status) and field 8 (Updated)
# Use a temp file for safe in-place editing
TEMP_FILE=$(mktemp)
while IFS= read -r line; do
  if echo "$line" | grep -q "^| *${TASK_ID} *|"; then
    # Replace status (field 4) and updated date (field 8)
    echo "$line" | awk -F'|' -v new_status="$NEW_STATUS" -v today="$TODAY" \
      'BEGIN{OFS="|"} {
        gsub(/^ +| +$/, "", $4);
        $4 = " " new_status " ";
        # Update the date field (last data field before trailing |)
        n = NF;
        gsub(/^ +| +$/, "", $n);
        # Field 8 is Updated
        $8 = " " today " ";
        print
      }'
  else
    echo "$line"
  fi
done < "$BOARD_FILE" > "$TEMP_FILE"
mv "$TEMP_FILE" "$BOARD_FILE"

# Answer the callback with a toast
answer_callback "$TOAST"

# Log to task-log.jsonl
LOG_FILE="${TASKS_DIR}/task-log.jsonl"
jq -n -c \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg action "$ACTION" \
  --arg team "$TEAM" \
  --arg task_id "$TASK_ID" \
  --arg old_status "$CURRENT_STATUS" \
  --arg new_status "$NEW_STATUS" \
  --arg source "telegram" \
  '{ts: $ts, action: $action, team: $team, task_id: $task_id, old_status: $old_status, new_status: $new_status, source: $source}' \
  >> "$LOG_FILE"

# Re-send the task card with updated state
"${SCRIPTS_DIR}/telegram-task-cards.sh" "$CHAT_ID" "$TEAM" "$TASK_ID"

# Remove buttons from the original message by editing it
TASK_NAME=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $3); print $3}')
edit_message "*${TASK_ID}* — ${TASK_NAME}
_Status changed: \`${CURRENT_STATUS}\` -> \`${NEW_STATUS}\`_" ""

echo "Processed: ${ACTION} ${TEAM}:${TASK_ID} (${CURRENT_STATUS} -> ${NEW_STATUS})"
