#!/bin/bash
# PostToolUse hook (matcher: SendMessage): sender-side message mirror.
#
# A hook cannot read Claude Code's own inbox (its poller prunes it within a
# second), so capture each message at the sender, where tool_input shows it,
# and append it to <root>/<lead session id>/<recipient>.jsonl for the
# recipient's PreToolUse hook (midturn-inbox-inject.sh). Both sides derive the
# lead session id from their own argv (lib/cc-agent-identity.sh).
#
# Fail-open: any error exits 0 and leaves the tool result alone.
set -uo pipefail
trap 'exit 0' ERR

LIB="$HOME/.claude/hooks/lib/cc-agent-identity.sh"
[ -r "$LIB" ] || exit 0
# shellcheck source=/dev/null
. "$LIB" 2>/dev/null || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# One jq call for every field. A failed send (unknown recipient) is skipped, or
# the recipient would see a message Claude Code never queued. An object message
# is a protocol frame (shutdown, plan approval) Claude Code routes itself, so
# BODY is empty for it. TS has milliseconds, to order two sends in one second.
TOOL="" SESSION_ID="" TO="" OK="" BODY="" SUMMARY="" TS=""
eval "$(jq -r '
    (if (.tool_response | type) == "object" then (if .tool_response.success == false then "no" else "yes" end)
     else (.tool_response | tostring | if test("\"success\"\\s*:\\s*false") then "no" else "yes" end) end) as $ok
    | now as $t
    | @sh "TOOL=\(.tool_name // "") SESSION_ID=\(.session_id // "") TO=\(.tool_input.to // "") OK=\($ok) BODY=\(if (.tool_input.message | type) == "string" then .tool_input.message else "" end) SUMMARY=\(.tool_input.summary // "") TS=\(($t | floor | strftime("%Y-%m-%dT%H:%M:%S")) + "." + ((($t * 1000 | floor) % 1000) + 1000 | tostring | .[1:]) + "Z")"' 2>/dev/null)" || exit 0
[ "$TOOL" = "SendMessage" ] && [ -n "$TO" ] && [ "$OK" = "yes" ] && [ -n "$BODY" ] || exit 0
# Idle notifications and other JSON frames sent as strings are control-plane noise.
case "$BODY" in '{'*'"type"'*) exit 0 ;; esac

cc_resolve_identity "$SESSION_ID"
NS="$CC_LEAD_SID"
TO_SAFE=$(cc_sanitize_component "$TO")
[ -n "$NS" ] && [ -n "$TO_SAFE" ] || exit 0

cc_ensure_root || { cc_log "mirror: channel root unusable, not mirroring"; exit 0; }
# Sweep finished teams first. Cursors are kept: deleting a live agent's cursor
# would replay messages it has seen.
find "$CC_ROOT" -mindepth 1 -maxdepth 2 ! -name '.cursor-*' -mmin "+$(( CC_MAX_AGE_S / 60 > 0 ? CC_MAX_AGE_S / 60 : 1 ))" -delete 2>/dev/null || true
DIR="$CC_ROOT/$NS"
[ -d "$DIR" ] || mkdir "$DIR" 2>/dev/null || exit 0
OUT="$DIR/$TO_SAFE.jsonl"
# A planted symlink would redirect the append; a foreign file would poison it.
if [ -e "$OUT" ] && ! cc_is_own_file "$OUT"; then
    cc_log "mirror: refusing to write non-owned $OUT"
    exit 0
fi

LINE=$(jq -cn --arg from "$CC_AGENT_NAME" --arg to "$TO_SAFE" --arg text "${BODY:0:4000}" \
              --arg summary "${SUMMARY:0:200}" --arg ts "$TS" \
        '{from:$from,to:$to,text:$text,summary:$summary,ts:$ts}' 2>/dev/null) || exit 0

# Trim and append under one lock: trimming outside it loses messages that
# concurrent senders append during the rewrite. Keep the file under 512 KB by
# cutting it to its newest half.
MAXB=524288
cc_lock "$DIR/.lock.d" 5 || true
if [ -f "$OUT" ] && [ "$(( $(wc -c < "$OUT" 2>/dev/null || echo 0) ))" -gt "$MAXB" ]; then
    TRIM="$OUT.trim.$$"
    if tail -c $((MAXB / 2)) "$OUT" 2>/dev/null | tail -n +2 > "$TRIM" 2>/dev/null; then
        mv "$TRIM" "$OUT" 2>/dev/null || rm -f "$TRIM" 2>/dev/null || true
    else
        rm -f "$TRIM" 2>/dev/null || true
    fi
fi
printf '%s\n' "$LINE" >> "$OUT" 2>/dev/null || true
cc_unlock

cc_log "mirror: $CC_AGENT_NAME -> $TO_SAFE ns=${NS:0:8} bytes=${#BODY}"
exit 0
