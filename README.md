# claude-code-telegram-toolkit

Interactive Telegram controls for Claude Code — manage task boards, approve/reject work, and send rich messages with inline keyboards, all from your phone.

## What This Is

A set of 5 bash scripts that extend [Claude Code's Telegram channels integration](https://docs.anthropic.com/en/docs/claude-code/channels) with **interactive inline keyboards**. Press buttons on your phone to approve tasks, navigate board summaries, change task status, and more — no typing required.

Built for managing AI agent task boards remotely, but works for any Claude Code workflow that benefits from Telegram-based controls.

### How It Works

```
You (phone)                    Your machine
    |                              |
    |  tap "Approve WF-018"        |
    |----------------------------->|
    |                              |  telegram-poll.sh receives callback
    |                              |  telegram-callback-handler.sh processes it
    |                              |  updates task board .md file
    |                              |  telegram-task-cards.sh sends updated card
    |  updated card with new       |
    |  status + new buttons        |
    |<-----------------------------|
```

**telegram-reply.sh** sends messages with optional inline keyboard buttons. **telegram-poll.sh** long-polls for button presses. **telegram-callback-handler.sh** routes callbacks to the right action. **telegram-task-cards.sh** renders individual tasks as rich cards. **telegram-board-summary.sh** shows filterable overviews of all boards.

## Screenshots

Screenshots coming soon.

## Prerequisites

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) with Telegram channels enabled
- A Telegram bot token (via [@BotFather](https://t.me/botfather))
- `TELEGRAM_BOT_TOKEN` saved in `~/.claude/channels/telegram/.env`
- `jq` and `curl` installed

## Quick Start

```bash
# Clone
git clone https://github.com/OhandAredotjGN/claude-code-telegram-toolkit.git
cd claude-code-telegram-toolkit

# Make scripts executable
chmod +x telegram-*.sh

# Set your default chat ID (get it by messaging @userinfobot on Telegram)
export TELEGRAM_DEFAULT_CHAT_ID="your_chat_id"

# Point to your task boards directory
export CLAUDE_TASKS_DIR="/path/to/your/.claude/tasks"

# Send a test message
./telegram-reply.sh "Hello from Claude Code!"

# Send a message with buttons
./telegram-reply.sh "Pick one:" \
  --keyboard '[{"text":"Option A","callback_data":"pick:a"},{"text":"Option B","callback_data":"pick:b"}]'

# Start the callback poller (runs in foreground)
./telegram-poll.sh

# In another terminal — send a board summary
./telegram-board-summary.sh "$TELEGRAM_DEFAULT_CHAT_ID" all

# Send a specific task card
./telegram-task-cards.sh "$TELEGRAM_DEFAULT_CHAT_ID" web-feature-lead WF-018
```

## Scripts

| Script | Purpose | Usage |
|--------|---------|-------|
| **telegram-reply.sh** | Send messages with optional inline keyboard buttons | `./telegram-reply.sh [chat_id] <message> [--keyboard '<json>']` |
| **telegram-poll.sh** | Long-poll for callback queries, route to handler | `./telegram-poll.sh` (runs in foreground) |
| **telegram-callback-handler.sh** | Process inline keyboard button presses | Called by `telegram-poll.sh` automatically |
| **telegram-task-cards.sh** | Send a task as a rich card with action buttons | `./telegram-task-cards.sh <chat_id> <team> <task_id>` |
| **telegram-board-summary.sh** | Board overview with filter navigation buttons | `./telegram-board-summary.sh <chat_id> [filter]` |

### telegram-reply.sh

Sends a Telegram message with optional inline keyboard buttons. Supports both single-row and multi-row keyboard layouts.

```bash
# Simple message
./telegram-reply.sh "Deploy complete"

# With chat_id
./telegram-reply.sh 123456789 "Deploy complete"

# Single row of buttons
./telegram-reply.sh "Approve this change?" \
  --keyboard '[{"text":"Yes","callback_data":"approve"},{"text":"No","callback_data":"reject"}]'

# Multi-row keyboard
./telegram-reply.sh "Choose:" \
  --keyboard '[[{"text":"Row 1 Btn","callback_data":"r1"}],[{"text":"Row 2 Btn","callback_data":"r2"}]]'
```

### telegram-poll.sh

Runs a long-polling loop that listens for inline keyboard button presses and routes them to the callback handler. Persists its offset to `/tmp/telegram-poll-offset` so it survives restarts without replaying old callbacks.

```bash
# Start polling (Ctrl+C to stop)
./telegram-poll.sh
```

### telegram-callback-handler.sh

Processes button presses. Handles two types of callbacks:

- **Board navigation** (`board:all`, `board:done`, `board:blocked`, etc.) — sends a filtered board summary
- **Task actions** (`approve:team:TASK-ID`, `reject:team:TASK-ID`, etc.) — updates the task status in the Markdown file, logs the change, and sends an updated task card

Supported task actions: `approve`, `reject`, `start`, `done`, `block`, `unblock`.

### telegram-task-cards.sh

Renders a single task from a Markdown board file as a rich Telegram message with context-aware action buttons:

- **queued** tasks get a "Start" button
- **in-progress** tasks get "Block" and "Done" buttons
- **done/qa-needed** tasks get "Approve" and "Reject" buttons
- **blocked** tasks get an "Unblock" button
- **approved/rejected** tasks show no buttons (terminal states)

### telegram-board-summary.sh

Scans all Markdown board files in your tasks directory, counts tasks by status, and sends a summary with navigation buttons. Tap a filter button to see just those tasks.

Available filters: `all`, `done`, `blocked`, `human`, `queued`, `in-progress`, `qa-needed`, `approved`.

## Task Board Format

The scripts expect Markdown files with pipe-delimited task tables:

```markdown
| ID | Task | Status | Gate | Assigned | Notes | Updated |
|---|---|---|---|---|---|---|
| WF-001 | Add user authentication | in-progress | verify | @web-lead | Working on OAuth | 2026-04-06 |
| WF-002 | Fix mobile layout | queued | code-review | @ui-dev | | 2026-04-05 |
| WF-003 | Update API docs | done | human | @docs-lead | Ready for review | 2026-04-06 |
```

**Fields:**
- **ID**: Unique task identifier (must match pattern `[A-Z]+-[0-9]+`, e.g., `WF-001`, `API-042`)
- **Task**: Description of the work
- **Status**: One of `queued`, `in-progress`, `done`, `qa-needed`, `blocked`, `approved`, `rejected`
- **Gate**: Approval gate type (e.g., `verify`, `human`, `code-review`)
- **Assigned**: Who owns the task
- **Notes**: Freeform notes (truncated to 100 chars in cards)
- **Updated**: Date of last status change (auto-updated by callback handler)

Board files are auto-discovered from `$CLAUDE_TASKS_DIR`. Any `.md` file (except `PROTOCOL.md` and `README.md`) is treated as a board.

## Configuration

| Environment Variable | Default | Purpose |
|---------------------|---------|---------|
| `CLAUDE_TASKS_DIR` | `.claude/tasks` | Directory containing task board `.md` files |
| `CLAUDE_TELEGRAM_SCRIPTS_DIR` | Script's own directory | Where the toolkit scripts live (for cross-script calls) |
| `TELEGRAM_DEFAULT_CHAT_ID` | _(none)_ | Default Telegram chat ID when not passed as argument |

The bot token is always read from `~/.claude/channels/telegram/.env` (the standard Claude Code Telegram channels path):

```
TELEGRAM_BOT_TOKEN=123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11
```

## Extending

### Adding Custom Callbacks

The callback handler uses a simple prefix-matching pattern. To add your own:

1. Add a new `if [[ "$CALLBACK_DATA" == yourprefix:* ]]` block in `telegram-callback-handler.sh` before the task action handler
2. Call `answer_callback "Toast text"` to dismiss the loading spinner
3. Use `edit_message` to update the original message, or call `telegram-reply.sh` to send a new one

```bash
# Example: add a "deploy" callback
if [[ "$CALLBACK_DATA" == deploy:* ]]; then
  ENV="${CALLBACK_DATA#deploy:}"
  answer_callback "Deploying to ${ENV}..."
  # Your deploy logic here
  "${SCRIPTS_DIR}/telegram-reply.sh" "$CHAT_ID" "Deployed to ${ENV}"
  exit 0
fi
```

### Adding New Task Actions

Add a new case to the `case "$ACTION"` block in `telegram-callback-handler.sh`:

```bash
  pause)
    NEW_STATUS="paused"
    TOAST="Paused ${TASK_ID}"
    ;;
```

Then add matching buttons in `telegram-task-cards.sh`'s `build_keyboard` function.

## License

MIT -- see [LICENSE](LICENSE).
