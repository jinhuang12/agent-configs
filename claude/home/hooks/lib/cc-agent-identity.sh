#!/bin/bash
# Shared helpers for the mid-turn message hooks (midturn-inbox-inject.sh and
# teammate-mirror.sh). Source it, then call cc_resolve_identity "$SESSION_ID".
#
# Identity comes from the nearest ancestor claude process's argv. A teammate is
# spawned as `claude --agent-id <name>@<team> --agent-name <name>
# --parent-session-id <lead session id> ...`; the lead has none of these flags.
# On 2.1.318 nothing cheaper carries the lead id: the team config's
# leadSessionId is stale, and neither the hook payload nor the env has it.
#
# Sets (always defined):
#   CC_AGENT_NAME     this agent's mailbox name, "team-lead" for the lead
#   CC_LEAD_SID       lead session id, the side-channel namespace
#   CC_OWN_SID        this process's own session id
#   CC_ARGV_AGENT_ID  this process's --agent-id, empty for the lead. A hook
#                     input whose agent_id differs is an in-process subagent.
#
# Runs on macOS (BSD userland, no flock, no /proc) and Linux. Every function is
# best-effort and never fails the caller: these hooks sit on every tool call.

CC_ROOT="${CC_MSG_MIRROR_DIR:-/tmp/cc-msg-mirror-${UID:-0}}"
CC_LOG_FILE="${CC_MIDTURN_INJECT_LOG:-$HOME/.claude/logs/midturn-inject.log}"
# One max age for the reader's window and the writer's sweep, so they agree.
CC_MAX_AGE_S="${CC_MIDTURN_MAX_AGE_S:-7200}"
case "$CC_MAX_AGE_S" in ''|*[!0-9]*) CC_MAX_AGE_S=7200 ;; esac
# Every file these hooks create holds message text or state.
umask 077

cc_log() { # append one line, rotating at 5 MB
    [ -d "${CC_LOG_FILE%/*}" ] || mkdir -p "${CC_LOG_FILE%/*}" 2>/dev/null || return 0
    if [ -f "$CC_LOG_FILE" ] && [ "$(( $(wc -c < "$CC_LOG_FILE" 2>/dev/null || echo 0) ))" -gt 5242880 ]; then
        mv "$CC_LOG_FILE" "$CC_LOG_FILE.1" 2>/dev/null || true
    fi
    echo "[$(date +%H:%M:%S)] $*" >> "$CC_LOG_FILE" 2>/dev/null || true
}

# mkdir lock: atomic on every POSIX filesystem, and flock does not exist on
# macOS. A lock whose owner is gone is broken rather than waited on. Released
# by cc_unlock or, since a mkdir lock outlives its process, at exit.
CC_HELD_LOCK=""
cc_lock() { # $1 = lock dir, $2 = timeout seconds (default 5); 0 when held
    local d="${1:-}" tries=0 owner=""
    [ -n "$d" ] || return 1
    if [ -d "$d" ]; then
        [ -f "$d/pid" ] && owner=$(<"$d/pid")
        if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then rm -rf "$d" 2>/dev/null; fi
    fi
    while ! mkdir "$d" 2>/dev/null; do
        tries=$((tries + 1))
        [ "$tries" -ge $(( ${2:-5} * 20 )) ] && return 1
        sleep 0.05 2>/dev/null || sleep 1
    done
    printf '%s' "$$" > "$d/pid" 2>/dev/null
    CC_HELD_LOCK="$d"
    trap 'cc_unlock' EXIT
    return 0
}
cc_unlock() {
    [ -n "$CC_HELD_LOCK" ] && rm -rf "$CC_HELD_LOCK" 2>/dev/null
    CC_HELD_LOCK=""
    return 0
}

# Set CC_ARGV to the argv of the nearest ancestor whose argv[0] is a claude
# binary. Basename match, not substring: shells in between carry ~/.claude
# paths. `ps -o args=` joins argv with spaces; the flag values read here have
# none.
cc_ancestor_claude_argv() {
    local pid="${1:-$PPID}" depth=0 ppid args argv0
    CC_ARGV=()
    while [ -n "$pid" ] && [ "$pid" -gt 1 ] 2>/dev/null && [ "$depth" -lt 8 ]; do
        ppid=""; args=""
        read -r ppid args < <(ps -o ppid=,args= -p "$pid" 2>/dev/null) || true
        argv0="${args%% *}"
        case "${argv0##*/}" in
            claude|claude.exe) read -r -a CC_ARGV <<< "$args"; return 0 ;;
        esac
        pid="$ppid"; depth=$((depth + 1))
    done
    return 1
}

# Strip anything that could escape a path component: recipient names come from
# model-authored tool input.
cc_sanitize_component() {
    local s="${1:-}"
    s="${s//[^A-Za-z0-9._@-]/_}"
    s="${s//../_}"
    printf '%s' "${s:0:96}"
}

cc_resolve_identity() {
    CC_OWN_SID=$(cc_sanitize_component "${1:-}")
    CC_AGENT_NAME="team-lead"
    CC_LEAD_SID="$CC_OWN_SID"
    CC_ARGV_AGENT_ID=""
    local i name="" psid=""
    cc_ancestor_claude_argv || return 0
    for ((i = 1; i < ${#CC_ARGV[@]}; i++)); do
        case "${CC_ARGV[i-1]}" in
            --agent-name)        name="${CC_ARGV[i]}" ;;
            --parent-session-id) psid="${CC_ARGV[i]}" ;;
            --agent-id)          CC_ARGV_AGENT_ID="${CC_ARGV[i]}" ;;
        esac
    done
    # No --agent-name means the main process: the lead, namespaced by its own id.
    if [ -n "$name" ]; then
        CC_AGENT_NAME=$(cc_sanitize_component "$name")
        CC_LEAD_SID=$(cc_sanitize_component "${psid:-$CC_OWN_SID}")
    fi
    return 0
}

# The root path is predictable, so another local user could pre-create it.
# cc_root_ok: usable only if it is a real directory we own (all builtins).
# cc_ensure_root (writer only): also create it and force mode 700.
cc_root_ok() { [ ! -L "$CC_ROOT" ] && [ -d "$CC_ROOT" ] && [ -O "$CC_ROOT" ]; }
cc_ensure_root() {
    [ -d "$CC_ROOT" ] || mkdir -p -m 700 "$CC_ROOT" 2>/dev/null
    cc_root_ok && chmod 700 "$CC_ROOT" 2>/dev/null
}

# True only for a regular file we own that is not a symlink, so a planted file
# cannot steer behaviour.
cc_is_own_file() {
    [ -n "${1:-}" ] && [ ! -L "$1" ] && [ -f "$1" ] && [ -O "$1" ]
}
