#!/usr/bin/env bash
# telegram-board-summary.sh — Send a board summary with navigation buttons
# Usage: ./telegram-board-summary.sh <chat_id> [filter]
# Filters: all, done, blocked, human, queued, in-progress, qa-needed, approved
# Example: ./telegram-board-summary.sh 123456789 done

set -euo pipefail

TOKEN=$(grep TELEGRAM_BOT_TOKEN ~/.claude/channels/telegram/.env | cut -d= -f2)
TASKS_DIR="${CLAUDE_TASKS_DIR:-.claude/tasks}"

if [ $# -lt 1 ]; then
  echo "Usage: telegram-board-summary.sh <chat_id> [filter]"
  exit 1
fi

CHAT_ID="$1"
FILTER="${2:-all}"

# Auto-discover team boards (any .md file with a task table)
BOARD_FILES=$(find "$TASKS_DIR" -maxdepth 1 -name "*.md" ! -name "PROTOCOL.md" ! -name "README.md" -exec basename {} .md \; 2>/dev/null | sort)

if [ -z "$BOARD_FILES" ]; then
  echo "No board files found in ${TASKS_DIR}"
  echo "Create Markdown files with task tables in that directory."
  echo "Expected format: | ID | Task | Status | Gate | Assigned | Notes | Updated |"
  exit 1
fi

# Count tasks by status using simple counters
COUNT_QUEUED=0
COUNT_IN_PROGRESS=0
COUNT_DONE=0
COUNT_QA_NEEDED=0
COUNT_BLOCKED=0
COUNT_APPROVED=0
COUNT_REJECTED=0
COUNT_TOTAL=0
COUNT_HUMAN=0

ATTENTION_ITEMS=""

for team in $BOARD_FILES; do
  board="${TASKS_DIR}/${team}.md"
  [ -f "$board" ] || continue

  while IFS= read -r row; do
    task_id=$(echo "$row" | awk -F'|' '{gsub(/^ +| +$/, "", $2); print $2}')
    task_name=$(echo "$row" | awk -F'|' '{gsub(/^ +| +$/, "", $3); print $3}')
    status=$(echo "$row" | awk -F'|' '{gsub(/^ +| +$/, "", $4); print $4}')
    gate=$(echo "$row" | awk -F'|' '{gsub(/^ +| +$/, "", $5); print $5}')

    # Skip non-task rows (header, separator, empty)
    echo "$task_id" | grep -qE '^[A-Z]+-[0-9]+$' || continue
    [ -n "$status" ] || continue

    COUNT_TOTAL=$((COUNT_TOTAL + 1))

    case "$status" in
      queued)       COUNT_QUEUED=$((COUNT_QUEUED + 1)) ;;
      in-progress)  COUNT_IN_PROGRESS=$((COUNT_IN_PROGRESS + 1)) ;;
      done)         COUNT_DONE=$((COUNT_DONE + 1)) ;;
      qa-needed)    COUNT_QA_NEEDED=$((COUNT_QA_NEEDED + 1)) ;;
      blocked)      COUNT_BLOCKED=$((COUNT_BLOCKED + 1)) ;;
      approved)     COUNT_APPROVED=$((COUNT_APPROVED + 1)) ;;
      rejected)     COUNT_REJECTED=$((COUNT_REJECTED + 1)) ;;
    esac

    if [ "$gate" = "human" ]; then
      COUNT_HUMAN=$((COUNT_HUMAN + 1))
    fi

    # Build attention items for the selected filter
    SHOW=false
    if [ "$FILTER" = "all" ]; then
      SHOW=true
    elif [ "$FILTER" = "human" ] && [ "$gate" = "human" ]; then
      SHOW=true
    elif [ "$FILTER" = "$status" ]; then
      SHOW=true
    fi

    if [ "$SHOW" = "true" ]; then
      case "$status" in
        queued)       emoji="[Q]" ;;
        in-progress)  emoji="[P]" ;;
        done)         emoji="[D]" ;;
        qa-needed)    emoji="[QA]" ;;
        blocked)      emoji="[B]" ;;
        approved)     emoji="[OK]" ;;
        rejected)     emoji="[X]" ;;
        *)            emoji="[?]" ;;
      esac
      ATTENTION_ITEMS="${ATTENTION_ITEMS}${emoji} \`${task_id}\` ${task_name} (${team})
"
    fi
  done < "$board"
done

NEEDS_ACTION=$((COUNT_DONE + COUNT_QA_NEEDED + COUNT_BLOCKED))

MESSAGE="*Task Board Summary*
Filter: \`${FILTER}\`

*Counts:*
Queued: ${COUNT_QUEUED}
In Progress: ${COUNT_IN_PROGRESS}
Done (pending review): ${COUNT_DONE}
QA Needed: ${COUNT_QA_NEEDED}
Blocked: ${COUNT_BLOCKED}
Approved: ${COUNT_APPROVED}
Total: ${COUNT_TOTAL}

Needs attention: ${NEEDS_ACTION} tasks"

# Add filtered items (limit to 15)
if [ -n "$ATTENTION_ITEMS" ]; then
  LINE_COUNT=$(echo "$ATTENTION_ITEMS" | wc -l | tr -d ' ')
  if [ "$LINE_COUNT" -gt 15 ]; then
    ATTENTION_ITEMS=$(echo "$ATTENTION_ITEMS" | head -15)
    REMAINING=$((LINE_COUNT - 15))
    ATTENTION_ITEMS="${ATTENTION_ITEMS}
_...and ${REMAINING} more_"
  fi
  MESSAGE="${MESSAGE}

*Tasks (${FILTER}):*
${ATTENTION_ITEMS}"
fi

# Build inline keyboard navigation
KEYBOARD="[
  [{\"text\":\"All (${COUNT_TOTAL})\",\"callback_data\":\"board:all\"},{\"text\":\"Done (${COUNT_DONE})\",\"callback_data\":\"board:done\"}],
  [{\"text\":\"Blocked (${COUNT_BLOCKED})\",\"callback_data\":\"board:blocked\"},{\"text\":\"Human (${COUNT_HUMAN})\",\"callback_data\":\"board:human\"}],
  [{\"text\":\"Queued (${COUNT_QUEUED})\",\"callback_data\":\"board:queued\"},{\"text\":\"In Prog (${COUNT_IN_PROGRESS})\",\"callback_data\":\"board:in-progress\"}]
]"

PAYLOAD=$(jq -n \
  --arg chat_id "$CHAT_ID" \
  --arg text "$MESSAGE" \
  --argjson keyboard "$KEYBOARD" \
  '{chat_id: $chat_id, text: $text, parse_mode: "Markdown", reply_markup: {inline_keyboard: $keyboard}}')

RESULT=$(curl -s -X POST "https://api.telegram.org/bot${TOKEN}/sendMessage" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD")

echo "$RESULT" | jq -r 'if .ok then "Sent board summary (msg_id: \(.result.message_id))" else "Failed: \(.description)" end'
