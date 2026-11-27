#!/bin/bash
# Emit the instruction on the 1st prompt and every Nth after (1, 6, 11, ...).
# Counter is kept per session so a new session always starts with the instruction.
N="${PROMPT_INSTRUCTION_EVERY:-2}"

session_id=$(jq -r '.session_id // "global"' 2>/dev/null)
state_dir="${TMPDIR:-/tmp}/claude-prompt-instruction"
mkdir -p "$state_dir"
state_file="$state_dir/${session_id:-global}"

count=$(cat "$state_file" 2>/dev/null)
count=$(( ${count:-0} + 1 ))
echo "$count" > "$state_file"

if (( (count - 1) % N == 0 )); then
  echo 'Follow the Concise ADHD rules: respond in concise plain english, inferred intent if needed, answer in the first sentence, one next action at the end.'
fi
exit 0
