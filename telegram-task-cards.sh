#!/usr/bin/env bash
# telegram-task-cards.sh — Send a task as a rich Telegram message with inline keyboard buttons
# Usage: ./telegram-task-cards.sh <chat_id> <team_file> <task_id>
# Example: ./telegram-task-cards.sh 123456789 web-feature-lead WF-018

set -euo pipefail

TOKEN=$(grep TELEGRAM_BOT_TOKEN ~/.claude/channels/telegram/.env | cut -d= -f2)
TASKS_DIR="${CLAUDE_TASKS_DIR:-.claude/tasks}"

if [ $# -lt 3 ]; then
  echo "Usage: telegram-task-cards.sh <chat_id> <team_file> <task_id>"
  echo "Example: telegram-task-cards.sh 123456789 web-feature-lead WF-018"
  exit 1
fi

CHAT_ID="$1"
TEAM="$2"
TASK_ID="$3"
BOARD_FILE="${TASKS_DIR}/${TEAM}.md"

if [ ! -f "$BOARD_FILE" ]; then
  echo "Error: Board file not found: ${BOARD_FILE}"
  exit 1
fi

# Parse the task row from the markdown table
# Table format: | ID | Task | Status | Gate | Assigned | Notes | Updated |
ROW=$(grep "^| *${TASK_ID} *|" "$BOARD_FILE" || true)

if [ -z "$ROW" ]; then
  echo "Error: Task ${TASK_ID} not found in ${BOARD_FILE}"
  exit 1
fi

# Extract fields (pipe-delimited, trim whitespace)
TASK_NAME=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $3); print $3}')
STATUS=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $4); print $4}')
GATE=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $5); print $5}')
ASSIGNED=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $6); print $6}')
NOTES=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $7); print $7}')
UPDATED=$(echo "$ROW" | awk -F'|' '{gsub(/^ +| +$/, "", $8); print $8}')

# Truncate notes to ~100 chars
if [ ${#NOTES} -gt 100 ]; then
  NOTES="${NOTES:0:100}..."
fi

# Status emoji mapping
status_emoji() {
  case "$1" in
    queued)       echo "Q" ;;
    in-progress)  echo "P" ;;
    done)         echo "D" ;;
    qa-needed)    echo "QA" ;;
    blocked)      echo "B" ;;
    approved)     echo "OK" ;;
    rejected)     echo "X" ;;
    *)            echo "?" ;;
  esac
}

EMOJI=$(status_emoji "$STATUS")

# Build message text
MESSAGE="*${TASK_ID}* — ${TASK_NAME}

[${EMOJI}] Status: \`${STATUS}\`
Gate: \`${GATE}\`
Team: \`${TEAM}\`
Assigned: ${ASSIGNED:-_unassigned_}
Updated: ${UPDATED}

${NOTES}"

# Build inline keyboard based on status
build_keyboard() {
  local status="$1"
  local team="$2"
  local task_id="$3"

  # Button labels kept short for mobile readability — no emojis, terse text
  case "$status" in
    done|qa-needed)
      echo "[[{\"text\":\"Approve ${task_id}\",\"callback_data\":\"approve:${team}:${task_id}\"},{\"text\":\"Reject ${task_id}\",\"callback_data\":\"reject:${team}:${task_id}\"}]]"
      ;;
    queued)
      echo "[[{\"text\":\"Start ${task_id}\",\"callback_data\":\"start:${team}:${task_id}\"}]]"
      ;;
    in-progress)
      echo "[[{\"text\":\"Block ${task_id}\",\"callback_data\":\"block:${team}:${task_id}\"},{\"text\":\"Done ${task_id}\",\"callback_data\":\"done:${team}:${task_id}\"}]]"
      ;;
    blocked)
      echo "[[{\"text\":\"Unblock ${task_id}\",\"callback_data\":\"unblock:${team}:${task_id}\"}]]"
      ;;
    approved|rejected)
      echo "[]"
      ;;
    *)
      echo "[]"
      ;;
  esac
}

KEYBOARD=$(build_keyboard "$STATUS" "$TEAM" "$TASK_ID")

# Send message
if [ "$KEYBOARD" = "[]" ]; then
  # No buttons
  PAYLOAD=$(jq -n \
    --arg chat_id "$CHAT_ID" \
    --arg text "$MESSAGE" \
    '{chat_id: $chat_id, text: $text, parse_mode: "Markdown"}')
else
  PAYLOAD=$(jq -n \
    --arg chat_id "$CHAT_ID" \
    --arg text "$MESSAGE" \
    --argjson keyboard "$KEYBOARD" \
    '{chat_id: $chat_id, text: $text, parse_mode: "Markdown", reply_markup: {inline_keyboard: $keyboard}}')
fi

RESULT=$(curl -s -X POST "https://api.telegram.org/bot${TOKEN}/sendMessage" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD")

echo "$RESULT" | jq -r 'if .ok then "Sent task card (msg_id: \(.result.message_id))" else "Failed: \(.description)" end'
