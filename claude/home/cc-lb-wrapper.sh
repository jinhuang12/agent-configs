#!/bin/bash
# cc-lb-wrapper.sh — round-robin AWS identity across accounts for every
# agent-team teammate Claude Code spawns (tmux/iterm2 modes).
#
# Rotation slots are AWS profiles (SigV4) and/or Bedrock API keys (bearer):
#   CC_LB_PROFILES          space-separated profile names (default: default; the ironfist profile is no longer used)
#   CC_LB_BEDROCK_KEY_FILES space-separated paths, one bearer token per file
#                           (files keep secrets out of settings.json; chmod 600)
#
# Wired via settings.json env: CLAUDE_CODE_TEAMMATE_COMMAND=<this script>.
# Claude Code uses this path as the exec target for each teammate, passing
# `--agent-id ... --agent-type ... [--model ...]` plus an env prefix that
# includes the orchestrator's AWS_PROFILE and AWS_BEARER_TOKEN_BEDROCK —
# /usr/bin/env does not clear the environment, so the export/unset below
# overrides the prefix (verified on 2.1.231).
#
# Bearer precedence (verified in the 2.1.231 bundle): when
# AWS_BEARER_TOKEN_BEDROCK is set, BOTH the bedrock and mantle clients use it
# and skip SigV4 entirely. Two consequences:
#   * a key slot works by exporting the token — AWS_PROFILE becomes irrelevant
#   * a profile slot MUST unset any inherited token, or the rotation is a no-op
#
# Scope: separate-process teammates only. Task-tool subagents run in-process
# and inherit their parent's identity, so each teammate's whole subagent
# fan-out shares that teammate's rotated slot.
#
# Region is left untouched: bare model ids (anthropic.claude-opus-4-8 etc.)
# resolve against the ambient AWS_REGION. A Bedrock API key is account+region
# scoped — its file should hold a key valid in the ambient region.
#
# Failure posture: never block the spawn. Any failure falls through and execs
# the real binary with the inherited env unchanged.
set -uo pipefail

# Stable symlink kept current by the installer. NOT a PATH lookup — a lookup
# could re-resolve to a wrapper and loop.
REAL_CLAUDE="${CLAUDE_REAL_BIN:-__HOME__/.local/bin/claude}"

# Profiles must name DISTINCT AWS accounts to buy real quota headroom.
# The rotation uses the `default` profile only; do not add `ironfist` back.
CC_LB_PROFILES="${CC_LB_PROFILES:-default}"
# Default key files: auto-discover ~/.claude/secrets/bedrock-key* — drop a key
# file there and it joins the rotation on the next spawn. The env override
# cannot be threaded through settings.json: the teammate spawn line only
# carries Claude Code's fixed allowlist, and CC_LB_* is not on it (verified —
# non-allowlisted settings env vars do not reach the pane). No-colon expansion
# so an EXPLICIT empty (CC_LB_BEDROCK_KEY_FILES=) disables key slots.
_default_keys=""
for _kf in "${HOME:-/root}"/.claude/secrets/bedrock-key*; do
    [ -f "$_kf" ] && _default_keys="$_default_keys $_kf"
done
CC_LB_BEDROCK_KEY_FILES="${CC_LB_BEDROCK_KEY_FILES-$_default_keys}"
CC_LB_STATE_DIR="${CC_LB_STATE_DIR:-/tmp/cc_lb_$(id -u 2>/dev/null || echo 0)}"

# ---- Route by model ----------------------------------------------------------
# Mythos: only account <aws-account-id> reaches it (Bedrock Mantle, us-west-2), and
# the Agent tool cannot name it (its model enum is sonnet/opus/haiku/fable).
# So a teammate named `mythos-*` gets --model rewritten to CC_LB_MYTHOS_MODEL
# and is pinned to that account, skipping the rotation. A teammate that already
# carries a Mythos id (one that inherited a Mythos lead) is pinned the same way.
# The `mythos` profile lives in ~/.aws/config with an ada credential_process,
# so no background `ada credentials update` is needed. Falls back to
# `default` (same account, static keys) if that profile is missing.
# Fable rotates over every slot like the other models: the API key accepts it
# (verified 2026-11-18; it used to return 400, data retention mode).
CC_LB_MYTHOS_MODEL="${CC_LB_MYTHOS_MODEL:-anthropic.claude-mythos-5-1[1m]}"
_model=""
_name=""
_prev=""
for _a in "$@"; do
    case "$_prev" in
        (--model) _model="$_a" ;;
        (--agent-name) _name="$_a" ;;
    esac
    case "$_a" in
        (--model=*) _model="${_a#--model=}" ;;
        (--agent-name=*) _name="${_a#--agent-name=}" ;;
    esac
    _prev="$_a"
done
_mythos=0
case "$_name" in (mythos-*) _mythos=1 ;; esac
case "$_model" in (*anthropic.claude-mythos-5*) _mythos=1 ;; esac
if [ "$_mythos" = 1 ]; then
    _args=()
    _prev=""
    _seen=0
    for _a in "$@"; do
        if [ "$_prev" = "--model" ]; then
            _a="$CC_LB_MYTHOS_MODEL"; _seen=1
        else
            case "$_a" in (--model=*) _a="--model=$CC_LB_MYTHOS_MODEL"; _seen=1 ;; esac
        fi
        _prev="$_a"
        _args+=("$_a")
    done
    [ "$_seen" = 1 ] || _args+=(--model "$CC_LB_MYTHOS_MODEL")
    _mp="${CC_LB_MYTHOS_PROFILE:-mythos}"
    grep -qxF "[profile $_mp]" "${AWS_CONFIG_FILE:-${HOME:-/root}/.aws/config}" 2>/dev/null || _mp=default
    export AWS_PROFILE="$_mp" AWS_REGION=us-west-2
    unset AWS_BEARER_TOKEN_BEDROCK
    {
        mkdir -p "$CC_LB_STATE_DIR" &&
        printf '%s\tslot=%s\tkind=pinned\targs=%s\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo -)" "$_mp" "${_args[*]}" \
            >> "$CC_LB_STATE_DIR/assignments.log"
    } 2>/dev/null || true
    exec "$REAL_CLAUDE" "${_args[@]}"
fi

# ---- Build the slot list ----------------------------------------------------
# profile:NAME — only for profiles that provably exist in the credentials
# file: the AWS SDK throws ProfileNotFound (hard failure, kills every model
# call) on a missing profile. Exact string match against headers — no regex.
_slots=()
_creds_file="${AWS_SHARED_CREDENTIALS_FILE:-${HOME:-/root}/.aws/credentials}"
if [ -r "$_creds_file" ]; then
    _hdrs=$(sed -nE 's/^[[:space:]]*\[[[:space:]]*(.*[^[:space:]])[[:space:]]*\][[:space:]]*$/\1/p' "$_creds_file" 2>/dev/null)
    for _p in $CC_LB_PROFILES; do
        while IFS= read -r _h; do
            if [ "$_h" = "$_p" ]; then _slots+=("profile:$_p"); break; fi
        done <<EOF
$_hdrs
EOF
    done
fi
# key:PATH — only readable, non-empty token files join the rotation.
for _kf in $CC_LB_BEDROCK_KEY_FILES; do
    if [ -r "$_kf" ] && [ -s "$_kf" ]; then
        _slots+=("key:$_kf")
    fi
done

# ---- Pick a slot by atomic round-robin --------------------------------------
# Lock primitive is mkdir (atomic, exists everywhere) — macOS ships no
# flock(1), and with flock the counter never ran: every pick silently fell
# back to $$ % n, which clumps because macOS PIDs stride in even steps.
_n=${#_slots[@]}
if [ "$_n" -gt 0 ]; then
    _idx=$(( $$ % _n ))   # fallback if the lock can't be taken
    if mkdir -p "$CC_LB_STATE_DIR" 2>/dev/null; then
        _lockdir="$CC_LB_STATE_DIR/lock.d"
        _locked=0
        _tries=0
        while :; do
            if mkdir "$_lockdir" 2>/dev/null; then _locked=1; break; fi
            _tries=$(( _tries + 1 ))
            [ "$_tries" -ge 100 ] && break
            sleep 0.05
        done
        if [ "$_locked" != 1 ]; then
            # ~5s without the lock: the holder's critical section is a few ms,
            # so the dir is a leftover from a killed holder (exec drops traps,
            # so no trap can guarantee cleanup) — break it once and retake.
            rmdir "$_lockdir" 2>/dev/null
            mkdir "$_lockdir" 2>/dev/null && _locked=1
        fi
        if [ "$_locked" = 1 ]; then
            _cur=$(cat "$CC_LB_STATE_DIR/ctr" 2>/dev/null)
            case "$_cur" in (*[!0-9]*|"") _cur=0 ;; esac
            _idx=$(( _cur % _n ))
            printf '%s' "$(( _cur + 1 ))" > "$CC_LB_STATE_DIR/ctr" 2>/dev/null
            rmdir "$_lockdir" 2>/dev/null
        fi
    fi
    _slot="${_slots[$_idx]}"
    _kind="${_slot%%:*}"
    _val="${_slot#*:}"
    _label="$_val"
    if [ "$_kind" = "key" ]; then
        _tok=$(tr -d '[:space:]' < "$_val" 2>/dev/null)
        if [ -n "$_tok" ]; then
            export AWS_BEARER_TOKEN_BEDROCK="$_tok"
            _label="keyfile:$(basename "$_val")"
        else
            _kind="skip"   # unreadable/empty at read time: leave env unchanged
        fi
    else
        export AWS_PROFILE="$_val"
        # An inherited bearer token would override the profile — drop it.
        unset AWS_BEARER_TOKEN_BEDROCK
    fi
    # Breadcrumb (never logs the token): cat $CC_LB_STATE_DIR/assignments.log
    {
        printf '%s\tslot=%s\tkind=%s\tidx=%s/%s\targs=%s\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo -)" \
            "$_label" "$_kind" "$_idx" "$_n" "$*" \
            >> "$CC_LB_STATE_DIR/assignments.log"
    } 2>/dev/null || true
fi

exec "$REAL_CLAUDE" "$@"
