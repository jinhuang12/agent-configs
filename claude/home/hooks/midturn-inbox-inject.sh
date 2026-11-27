#!/bin/bash
# PreToolUse hook: mid-turn teammate message injection (non-blocking).
#
# Claude Code delivers a teammate message only when the recipient's turn ends,
# so an agent in a long tool chain is deaf. Before each tool call, this hook
# reads the side channel that teammate-mirror.sh writes at the sender and
# injects any message the model has not seen yet as additionalContext.
#
# A side channel because Claude Code's own inbox cannot be read from a hook:
# its poller takes and prunes messages within a second.
#
# Dedup: inject only entries newer than max(cursor, last native delivery in
# the transcript, max age). Claude Code still delivers each message again at
# turn end; the injected text tells the model to ignore that copy.
#
# Fail-open: any error exits 0. This hook must never prevent a tool call.
set -uo pipefail

LIB="$HOME/.claude/hooks/lib/cc-agent-identity.sh"
[ -r "$LIB" ] || exit 0
# shellcheck source=/dev/null
. "$LIB" 2>/dev/null || exit 0
trap 'cc_log "ERR rc=$? line=$LINENO cmd=$BASH_COMMAND"; exit 0' ERR
DEBUG="${CC_MIDTURN_INJECT_DEBUG:-}"
dbg() { [ -n "$DEBUG" ] && cc_log "DEBUG: $*" || true; }
command -v jq >/dev/null 2>&1 || exit 0

TOOL_NAME="" SESSION_ID="" TRANSCRIPT_PATH="" AGENT_ID="" AGENT_TYPE=""
eval "$(jq -r '@sh "TOOL_NAME=\(.tool_name // "") SESSION_ID=\(.session_id // "") TRANSCRIPT_PATH=\(.transcript_path // "") AGENT_ID=\(.agent_id // "") AGENT_TYPE=\(.agent_type // "")"' 2>/dev/null)" || exit 0
[ -n "$TOOL_NAME" ] && [ -n "$SESSION_ID" ] || exit 0

# ── Cheap exits, before the process walk ──────────────────────────────────────
# In-process subagents share their host's session id and would eat its mail,
# and Claude Code drops additionalContext from some of them. Their generated
# ids have no "@"; a teammate's own id is "<name>@<team>" and is checked below.
case "$AGENT_ID" in ''|*@*) ;; *) exit 0 ;; esac
cc_root_ok || exit 0

cc_resolve_identity "$SESSION_ID"
if [ -f "$HOME/.claude/logs/.inject-id-debug" ]; then   # touch it if an agent goes deaf
    cc_log "idprobe: tool=$TOOL_NAME aid=${AGENT_ID:-<none>} argv_aid=${CC_ARGV_AGENT_ID:-<none>} atype=${AGENT_TYPE:-<none>} me=$CC_AGENT_NAME"
fi
# Mismatch, not presence: a process's own agent_id equals its --agent-id.
if [ -n "$AGENT_ID" ] && [ "$AGENT_ID" != "$CC_ARGV_AGENT_ID" ]; then exit 0; fi
dbg "tool=$TOOL_NAME me=$CC_AGENT_NAME ns=$CC_LEAD_SID own=$CC_OWN_SID"

# ── Candidate side-channel files ──────────────────────────────────────────────
# Mail to me in my lead's namespace, and, if I lead a sub-team myself, mail to
# "team-lead" in my own namespace.
FILES=()
f="$CC_ROOT/$CC_LEAD_SID/$CC_AGENT_NAME.jsonl"
[ -s "$f" ] && cc_is_own_file "$f" && FILES+=("$f")
f="$CC_ROOT/$CC_OWN_SID/team-lead.jsonl"
[ "$CC_OWN_SID" != "$CC_LEAD_SID" ] && [ -s "$f" ] && cc_is_own_file "$f" && FILES+=("$f")
[ "${#FILES[@]}" -gt 0 ] || exit 0

SIDECAR="$CC_ROOT/.cursor-${CC_OWN_SID:-unknown}.ts"
CURSOR=""
read_cursor() { # a corrupt or foreign cursor must not become a permanent cutoff
    CURSOR=""
    if [ -e "$SIDECAR" ]; then
        if cc_is_own_file "$SIDECAR"; then CURSOR=$(<"$SIDECAR") || CURSOR=""
        else rm -f "$SIDECAR" 2>/dev/null || true; fi
    fi
    case "$CURSOR" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]*) ;;
        *) CURSOR="" ;;
    esac
}

# build DELIVERED -> prints "newest count held" then the hook JSON, or nothing.
# The cutoff is the newest of the cursor, DELIVERED and the max-age floor (so a
# stale channel never replays old chatter). The budget is spent on whole
# messages, oldest first, and the cursor moves only past what was included, so
# a message that does not fit arrives on the next tool call.
MAX_CHARS=9500
build() {
    jq -Rsr --arg me "$CC_AGENT_NAME" --arg cursor "$CURSOR" --arg delivered "${1:-}" \
        --argjson age "$CC_MAX_AGE_S" --argjson max "$MAX_CHARS" '
    def blk: "<injected-teammate-message from=\"\(.from)\" ts=\"\(.ts // "unknown")\">\n\(.text | gsub("<(?=/?(?:injected-teammate-message|teammate-message|system-reminder|system|human|assistant)(?:[>\\s/]|$))"; "&lt;"))\n</injected-teammate-message>";
    ([$cursor, $delivered, ((now - $age | floor | strftime("%Y-%m-%dT%H:%M:%S")) + ".000Z")] | max) as $cutoff
    | [ split("\n")[] | select(length > 0) | (try fromjson catch empty) ]
    | map(select(type == "object" and (.text | type) == "string" and .from != $me and (.ts // "") > $cutoff))
    | sort_by(.ts // "")
    | map({ts: (.ts // ""), b: blk})
    | select(length > 0)
    | . as $blocks
    | (reduce $blocks[] as $e ({k: 0, len: 0, stop: false};
        if .stop then .
        else (($e.b | length) + 2) as $l
             | if (.len + $l) <= $max then {k: (.k + 1), len: (.len + $l), stop: false}
               else .stop = true end
        end) | .k) as $fit
    | (if $fit == 0 then 1 else $fit end) as $keep
    | ($blocks[:$keep]) as $kept
    | (($blocks | length) - $keep) as $held
    | ($kept | map(.b) | join("\n\n")) as $body
    | (if ($body | length) > $max
       then ($body[:$max] + "\n\n[... this one message is too long to show; its full text arrives at turn end]")
       else $body end) as $capped
    | "\(($kept | map(.ts) | max) // "") \($kept | length) \($held)\n" + ({hookSpecificOutput: {hookEventName: "PreToolUse",
        additionalContext: "\($kept | length) mid-turn teammate message(s), delivered early so you can react during your tool chain. Claude Code will deliver these again when your turn ends — ignore the duplicates then.\n\n\($capped)\(if $held > 0 then "\n\n[\($held) newer message(s) did not fit; they arrive on your next tool call.]" else "" end)"}} | tojson)
    ' "${FILES[@]}" 2>/dev/null
}

# ── First pass, unlocked: the common case (nothing new) ends here ─────────────
read_cursor
RESULT=$(build "") || exit 0
[ -n "$RESULT" ] || { dbg "nothing newer than cursor"; exit 0; }

# ── Something is pending ──────────────────────────────────────────────────────
# Serialise cursor read -> decide -> advance: a batch of parallel tool calls
# runs this hook concurrently, and each would inject the same message. Failing
# to lock is not fatal; a duplicate beats a blocked tool call.
cc_lock "$SIDECAR.lock.d" 5 || true
read_cursor

# Last native delivery. Only the tail matters, and tool results are also "user"
# rows, so require the tag in real message text: a Read or grep whose output
# contains it must not count as a delivery and swallow pending mail.
TP="$TRANSCRIPT_PATH"
if [ -n "$TP" ] && [ ! -f "$TP" ]; then   # EnterWorktree can add --claude-worktrees-* segments
    d=$(printf '%s' "${TP%/*}" | sed 's/--claude-worktrees-[^/]*//')
    [ -f "$d/${TP##*/}" ] && TP="$d/${TP##*/}"
fi
DELIVERED=""
if [ -f "$TP" ]; then
    DELIVERED=$(tail -c 4000000 "$TP" 2>/dev/null \
        | grep -F '<teammate-message teammate_id=' 2>/dev/null \
        | tail -n 40 \
        | jq -R -r 'try fromjson
            | select(.type == "user" and (has("toolUseResult") | not) and (.isMeta != true))
            | select(
                (if (.message.content | type) == "string" then .message.content
                 else ([.message.content[]? | select((.type // "") == "text") | .text // ""] | join("\n")) end)
                | contains("<teammate-message teammate_id="))
            | .timestamp // empty' 2>/dev/null \
        | tail -1) || DELIVERED=""
fi

RESULT=$(build "$DELIVERED") || exit 0
[ -n "$RESULT" ] || { dbg "delivered natively or by a parallel call"; exit 0; }
NEWEST="" COUNT=0 HELD=0 PAYLOAD=""
{ read -r NEWEST COUNT HELD; read -r PAYLOAD; } <<< "$RESULT" || true
[ -n "$NEWEST" ] && printf '%s' "$NEWEST" > "$SIDECAR" 2>/dev/null || true
cc_unlock
[ -n "$PAYLOAD" ] || exit 0

if [ -f "$HOME/.claude/logs/.inject-emit-debug" ]; then   # record the exact bytes handed over
    { printf '=== %s tool=%s bytes=%s\n' "$(date -u +%H:%M:%S)" "$TOOL_NAME" "${#PAYLOAD}"
      printf '%s\n' "$PAYLOAD"; } >> "$HOME/.claude/logs/inject-emit.log" 2>/dev/null || true
fi
printf '%s\n' "$PAYLOAD"
cc_log "injected: agent=$CC_AGENT_NAME count=$COUNT held=$HELD ns=${CC_LEAD_SID:0:8} session=${CC_OWN_SID:0:8}… bytes=${#PAYLOAD}"
exit 0
