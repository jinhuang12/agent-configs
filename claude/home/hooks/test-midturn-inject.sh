#!/bin/bash
# Test harness for midturn-inbox-inject.sh
# Exercises: solo session, team member, lead, subagent, dedup, truncation, performance
set -euo pipefail

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/midturn-inbox-inject.sh"
TEST_DIR=$(mktemp -d)
PASS=0
FAIL=0
TESTS_RUN=0

cleanup() { rm -rf "$TEST_DIR"; }
trap cleanup EXIT

# Colors
GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'

assert_empty() {
    TESTS_RUN=$((TESTS_RUN + 1))
    local desc="$1" output="$2"
    if [ -z "$output" ]; then
        echo -e "  ${GREEN}PASS${NC}: $desc"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $desc (expected empty, got: ${output:0:80})"
        FAIL=$((FAIL + 1))
    fi
}

assert_has_injection() {
    TESTS_RUN=$((TESTS_RUN + 1))
    local desc="$1" output="$2"
    if echo "$output" | jq -e '.hookSpecificOutput.additionalContext' &>/dev/null; then
        echo -e "  ${GREEN}PASS${NC}: $desc"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $desc (no hookSpecificOutput in: ${output:0:80})"
        FAIL=$((FAIL + 1))
    fi
}

assert_contains() {
    TESTS_RUN=$((TESTS_RUN + 1))
    local desc="$1" output="$2" pattern="$3"
    if echo "$output" | grep -q "$pattern"; then
        echo -e "  ${GREEN}PASS${NC}: $desc"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $desc (pattern '$pattern' not found)"
        FAIL=$((FAIL + 1))
    fi
}

assert_latency_under() {
    TESTS_RUN=$((TESTS_RUN + 1))
    local desc="$1" ms="$2" max_ms="$3"
    if [ "$ms" -lt "$max_ms" ]; then
        echo -e "  ${GREEN}PASS${NC}: $desc (${ms}ms < ${max_ms}ms)"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC}: $desc (${ms}ms >= ${max_ms}ms)"
        FAIL=$((FAIL + 1))
    fi
}

# ── Setup mock environment ──
setup_team() {
    local team="$1" agent="$2" lead_sid="${3:-}"
    local tdir="$TEST_DIR/teams/$team"
    mkdir -p "$tdir/inboxes"
    local members="[{\"name\": \"$agent\", \"agentId\": \"${agent}@${team}\", \"agentType\": \"general-purpose\"}]"
    local lead_field=""
    [ -n "$lead_sid" ] && lead_field=", \"leadSessionId\": \"$lead_sid\""
    echo "{\"name\": \"$team\", \"members\": $members $lead_field}" > "$tdir/config.json"
}

write_inbox() {
    local team="$1" agent="$2" from="$3" text="$4" ts="${5:-$(date -u +%Y-%m-%dT%H:%M:%S.000Z)}"
    local inbox="$TEST_DIR/teams/$team/inboxes/$agent.json"
    if [ -f "$inbox" ]; then
        local existing=$(cat "$inbox")
        echo "$existing" | jq --arg f "$from" --arg t "$text" --arg ts "$ts" \
            '. + [{from: $f, text: $t, timestamp: $ts}]' > "$inbox"
    else
        echo "[{\"from\": \"$from\", \"text\": \"$text\", \"timestamp\": \"$ts\"}]" > "$inbox"
    fi
}

write_transcript() {
    local path="$1" agent_name="$2" team_name="$3"
    echo "{\"type\": \"agent-name\", \"agentName\": \"$agent_name\", \"teamName\": \"$team_name\", \"sessionId\": \"test-session\"}" > "$path"
    echo "{\"type\": \"user\", \"message\": {\"role\": \"user\", \"content\": \"hello\"}, \"timestamp\": \"2026-01-01T00:00:00.000Z\"}" >> "$path"
}

run_hook() {
    local input="$1"
    echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true
}

make_input() {
    local tool="${1:-Bash}" transcript="${2:-}" session="${3:-sess-001}" agent_type="${4:-}"
    echo "{\"tool_name\": \"$tool\", \"transcript_path\": \"$transcript\", \"session_id\": \"$session\", \"agent_type\": \"$agent_type\"}"
}

# ══════════════════════════════════════════════════════════════════════
echo "═══ Test Suite: midturn-inbox-inject.sh ═══"
echo ""

# ── Test 1: Solo session (no teams dir) ──
echo "Test 1: Solo session — no teams directory"
SOLO_DIR=$(mktemp -d)
output=$(echo '{"tool_name":"Bash","transcript_path":"","session_id":"s1","agent_type":""}' | CLAUDE_CONFIG_DIR="$SOLO_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "exits clean with no output" "$output"
rm -rf "$SOLO_DIR"

# ── Test 2: Team member with unread messages ──
echo "Test 2: Team member with unread inbox messages"
setup_team "alpha" "worker-1"
TRANSCRIPT="$TEST_DIR/transcript-worker.jsonl"
write_transcript "$TRANSCRIPT" "worker-1" "alpha"
write_inbox "alpha" "worker-1" "team-lead" "Please review the PR" "2026-05-06T10:00:00.000Z"
# Clear any sidecar from previous run
rm -f /tmp/cc-midturn-inject-sess-002.ts 2>/dev/null
input=$(make_input "Bash" "$TRANSCRIPT" "sess-002")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "injects unread message" "$output"
assert_contains "contains sender" "$output" "team-lead"
assert_contains "contains message text" "$output" "Please review the PR"

# ── Test 3: No unread messages (self only) ──
echo "Test 3: Inbox with only self-sent messages"
setup_team "beta" "agent-a"
TRANSCRIPT="$TEST_DIR/transcript-self.jsonl"
write_transcript "$TRANSCRIPT" "agent-a" "beta"
echo '[{"from": "agent-a", "text": "my own msg", "timestamp": "2026-05-06T10:00:00.000Z"}]' > "$TEST_DIR/teams/beta/inboxes/agent-a.json"
rm -f /tmp/cc-midturn-inject-sess-003.ts 2>/dev/null
input=$(make_input "Read" "$TRANSCRIPT" "sess-003")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "no injection for self-only inbox" "$output"

# ── Test 4: Dedup — sidecar prevents re-injection ──
echo "Test 4: Sidecar prevents duplicate injection"
# Reuse test 2 setup — sidecar should exist from test 2
input=$(make_input "Bash" "$TRANSCRIPT" "sess-002")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "no re-injection (sidecar active)" "$output"

# ── Test 5: Lead detection via leadSessionId ──
echo "Test 5: Orchestrator/lead detection"
setup_team "gamma" "team-lead" "lead-sess-005"
echo '[{"from": "worker-1", "text": "task done", "timestamp": "2026-05-06T11:00:00.000Z"}]' > "$TEST_DIR/teams/gamma/inboxes/team-lead.json"
# Transcript without agentName (lead sessions often lack it)
LEAD_TRANSCRIPT="$TEST_DIR/transcript-lead.jsonl"
echo '{"type": "user", "message": {"role": "user", "content": "start"}, "timestamp": "2026-01-01T00:00:00.000Z"}' > "$LEAD_TRANSCRIPT"
rm -f /tmp/cc-midturn-inject-lead-sess-005.ts 2>/dev/null
input=$(make_input "Bash" "$LEAD_TRANSCRIPT" "lead-sess-005")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "lead gets injection" "$output"
assert_contains "from worker" "$output" "worker-1"

# ── Test 6: Subagent with agent_type but no identity → skipped ──
echo "Test 6: Subagent (agent_type set, no identity) is skipped"
EMPTY_TRANSCRIPT="$TEST_DIR/transcript-empty.jsonl"
echo '{"type": "user", "message": {"role": "user", "content": "hello"}}' > "$EMPTY_TRANSCRIPT"
rm -f /tmp/cc-midturn-inject-sess-006.ts 2>/dev/null
input=$(make_input "Bash" "$EMPTY_TRANSCRIPT" "sess-006" "general-purpose")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "subagent skipped" "$output"

# ── Test 7: Named subagent WITH inbox gets injection ──
echo "Test 7: Named subagent with inbox (agent_type set) gets injection"
setup_team "delta" "monitor-1"
MONITOR_TRANSCRIPT="$TEST_DIR/transcript-monitor.jsonl"
write_transcript "$MONITOR_TRANSCRIPT" "monitor-1" "delta"
write_inbox "delta" "monitor-1" "team-lead" "check status" "2026-05-06T12:00:00.000Z"
rm -f /tmp/cc-midturn-inject-sess-007.ts 2>/dev/null
input=$(make_input "Bash" "$MONITOR_TRANSCRIPT" "sess-007" "ammo-transcript-monitor")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "named subagent with inbox gets injection" "$output"

# ── Test 8: Messages already delivered (transcript has teammate-message) ──
echo "Test 8: Already-delivered messages are not re-injected"
setup_team "epsilon" "dev-1"
DEL_TRANSCRIPT="$TEST_DIR/transcript-delivered.jsonl"
write_transcript "$DEL_TRANSCRIPT" "dev-1" "epsilon"
# Add a delivery entry newer than the inbox message
echo '{"type": "user", "message": {"role": "user", "content": "<teammate-message teammate_id=\"abc\">old msg</teammate-message>"}, "timestamp": "2026-05-06T15:00:00.000Z"}' >> "$DEL_TRANSCRIPT"
write_inbox "epsilon" "dev-1" "lead" "old msg" "2026-05-06T14:00:00.000Z"
rm -f /tmp/cc-midturn-inject-sess-008.ts 2>/dev/null
input=$(make_input "Bash" "$DEL_TRANSCRIPT" "sess-008")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "delivered messages not re-injected" "$output"

# ── Test 9: Truncation at 10k chars ──
echo "Test 9: Long messages are truncated"
setup_team "zeta" "reader-1"
TRUNC_TRANSCRIPT="$TEST_DIR/transcript-trunc.jsonl"
write_transcript "$TRUNC_TRANSCRIPT" "reader-1" "zeta"
# Generate a message longer than 9500 chars
LONG_MSG=$(python3 -c "print('x' * 12000)")
echo "[{\"from\": \"spammer\", \"text\": \"$LONG_MSG\", \"timestamp\": \"2026-05-06T16:00:00.000Z\"}]" > "$TEST_DIR/teams/zeta/inboxes/reader-1.json"
rm -f /tmp/cc-midturn-inject-sess-009.ts 2>/dev/null
input=$(make_input "Bash" "$TRUNC_TRANSCRIPT" "sess-009")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "long message still produces output" "$output"
assert_contains "truncation marker present" "$output" "truncated"

# ── Test 10: Sidecar collision — two teams, same agent name ──
echo "Test 10: No sidecar collision with different session IDs"
setup_team "team-x" "builder"
setup_team "team-y" "builder"
TX_TRANSCRIPT="$TEST_DIR/transcript-tx.jsonl"
TY_TRANSCRIPT="$TEST_DIR/transcript-ty.jsonl"
write_transcript "$TX_TRANSCRIPT" "builder" "team-x"
write_transcript "$TY_TRANSCRIPT" "builder" "team-y"
write_inbox "team-x" "builder" "manager" "task A" "2026-05-06T17:00:00.000Z"
write_inbox "team-y" "builder" "manager" "task B" "2026-05-06T17:00:01.000Z"
rm -f /tmp/cc-midturn-inject-sess-010a.ts /tmp/cc-midturn-inject-sess-010b.ts 2>/dev/null
input_a=$(make_input "Bash" "$TX_TRANSCRIPT" "sess-010a")
input_b=$(make_input "Bash" "$TY_TRANSCRIPT" "sess-010b")
output_a=$(echo "$input_a" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
output_b=$(echo "$input_b" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "team-x builder gets injection" "$output_a"
assert_has_injection "team-y builder gets injection (no collision)" "$output_b"
assert_contains "team-x gets task A" "$output_a" "task A"
assert_contains "team-y gets task B" "$output_b" "task B"

# ── Test 11: Performance — large transcript ──
echo "Test 11: Performance with large transcript (tail -3000 optimization)"
setup_team "perf" "fast-agent"
PERF_TRANSCRIPT="$TEST_DIR/transcript-perf.jsonl"
write_transcript "$PERF_TRANSCRIPT" "fast-agent" "perf"
# Generate 50k lines of transcript filler
python3 -c "
import json
for i in range(50000):
    print(json.dumps({'type': 'assistant', 'message': {'role': 'assistant', 'content': f'step {i}'}, 'timestamp': f'2026-05-06T00:{i//3600:02d}:{(i%3600)//60:02d}.000Z'}))
" >> "$PERF_TRANSCRIPT"
write_inbox "perf" "fast-agent" "coordinator" "urgent update" "2026-05-06T23:59:59.000Z"
rm -f /tmp/cc-midturn-inject-sess-011.ts 2>/dev/null
input=$(make_input "Bash" "$PERF_TRANSCRIPT" "sess-011")
START_MS=$(date +%s%3N 2>/dev/null || python3 -c "import time; print(int(time.time()*1000))")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
END_MS=$(date +%s%3N 2>/dev/null || python3 -c "import time; print(int(time.time()*1000))")
ELAPSED=$((END_MS - START_MS))
assert_has_injection "50k-line transcript still injects" "$output"
assert_latency_under "completes under 500ms" "$ELAPSED" 500

# ── Test 12: Regression — delivery row early, 5000 filler lines after ──
echo "Test 12: Delivery row outside tail window is still detected (grep-narrow)"
setup_team "regress" "worker-r"
REG_TRANSCRIPT="$TEST_DIR/transcript-regress.jsonl"
write_transcript "$REG_TRANSCRIPT" "worker-r" "regress"
# Delivery row at line 3 (inside first few lines)
echo '{"type": "user", "message": {"role": "user", "content": "<teammate-message teammate_id=\"xyz\">old delivered msg</teammate-message>"}, "timestamp": "2026-05-06T10:00:30.000Z"}' >> "$REG_TRANSCRIPT"
# 5000 filler lines pushing delivery row way past any tail window
python3 -c "
import json
for i in range(5000):
    print(json.dumps({'type': 'assistant', 'message': {'role': 'assistant', 'content': f'filler {i}'}, 'timestamp': f'2026-05-06T11:{i//60:02d}:{i%60:02d}.000Z'}))
" >> "$REG_TRANSCRIPT"
# Inbox has the same message that was delivered (ts older than delivery ts)
write_inbox "regress" "worker-r" "lead" "old delivered msg" "2026-05-06T10:00:00.000Z"
rm -f /tmp/cc-midturn-inject-sess-012.ts 2>/dev/null
input=$(make_input "Bash" "$REG_TRANSCRIPT" "sess-012")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_empty "no re-injection when delivery row is far from tail" "$output"

# ── Test 13: Worktree path fixup ──
echo "Test 13: EnterWorktree transcript path mangling is resolved"
setup_team "wt-team" "wt-agent"
WT_REAL="$TEST_DIR/transcript-wt.jsonl"
write_transcript "$WT_REAL" "wt-agent" "wt-team"
write_inbox "wt-team" "wt-agent" "peer" "worktree msg" "2026-05-06T18:00:00.000Z"
# Simulate a mangled worktree path (--claude-worktrees-xxx segment inserted)
WT_MANGLED_DIR="$TEST_DIR/--claude-worktrees-abc123"
mkdir -p "$WT_MANGLED_DIR"
WT_MANGLED_PATH="$WT_MANGLED_DIR/transcript-wt.jsonl"
rm -f /tmp/cc-midturn-inject-sess-013.ts 2>/dev/null
input=$(make_input "Bash" "$WT_MANGLED_PATH" "sess-013")
output=$(echo "$input" | CLAUDE_CONFIG_DIR="$TEST_DIR" bash "$HOOK" 2>/dev/null || true)
assert_has_injection "worktree path fixup finds real transcript" "$output"

# ══════════════════════════════════════════════════════════════════════
echo ""
echo "═══ Results: $PASS passed, $FAIL failed (of $TESTS_RUN tests) ═══"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
