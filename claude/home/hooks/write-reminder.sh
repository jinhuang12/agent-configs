#!/bin/bash
# PostToolUse: keep the write-for-humans rule fresh before the agent drafts.
N="${WRITE_REMINDER_EVERY:-25}"         # background cadence, in tool calls
COOLDOWN="${WRITE_REMINDER_COOLDOWN:-8}" # min tool calls between reminders

input=$(cat)
session_id=$(jq -r '.session_id // "global"' <<<"$input")
tool=$(jq -r '.tool_name // empty' <<<"$input")
path=$(jq -r '.tool_input.file_path // empty' <<<"$input")

state_dir="${TMPDIR:-/tmp}/claude-write-reminder"; mkdir -p "$state_dir"
f="$state_dir/$session_id"
read -r count last <<<"$(cat "$f" 2>/dev/null)"
count=$(( ${count:-0} + 1 )); last=${last:-0}

remind=0
if [[ "$tool" == "Read" && "$path" =~ \.md$ && ! "$path" =~ (^|/)(evidence|CLAUDE)\.md$ ]]; then
  remind=1                               # just read a human-facing doc: edit likely next
elif (( count % N == 0 )); then
  remind=1                               # background refresh
fi
(( count - last < COOLDOWN )) && remind=0
(( remind )) && last=$count
echo "$count $last" > "$f"

if (( remind )); then
  msg="Reminder: Documents for humans follow the Writing for humans section of CLAUDE.md."
  jq -nc --arg m "$msg" '{hookSpecificOutput:{hookEventName:"PostToolUse", additionalContext:$m}}'
fi
exit 0