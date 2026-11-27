#!/bin/bash
# Carry the portable part of ~/.claude between machines.
#
#   bash claude/sync.sh export    this machine's ~/.claude  ->  claude/home/
#   bash claude/sync.sh install   claude/home/              ->  this machine's ~/.claude
#
# export writes the home directory as __HOME__, and install writes the new
# machine's home directory back. settings.json needs absolute paths in places
# that no shell expands (env values, marketplace paths), so they cannot be "~".
#
# install only adds and replaces files. Before it replaces a file it saves the
# old one beside it as <name>.bak-<time>. It never deletes anything, and it
# never touches ~/.claude/secrets: keys do not travel through git.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STORE="$HERE/home"
DEST="$HOME/.claude"
MARK="__HOME__"

# What travels: settings, the global CLAUDE.md, the scripts and the hooks, plus
# the output style that settings.json names. Skills, agents, plugins, MCP
# servers and sessions stay behind on purpose: set those up again by hand.
ITEMS=(settings.json CLAUDE.md statusline-command.sh cc-lb-wrapper.sh cc-lb-whois
       hooks output-styles)
# Left behind even inside the items above.
SKIP=(.DS_Store '*.bak*' __pycache__)
# Left out of settings.json at export: these plugin sources, every plugin that
# comes from them, and every permission rule that matches the pattern.
DROP_MARKETPLACES='["aim"]'
DROP_PERMISSIONS_RE='arcc'
# A file that matches is a key, not a setting. export stops when it finds one.
KEY_RE='ABSK[A-Za-z0-9+/=]{20,}|bedrock-api-key-[A-Za-z0-9]{10,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY|sk-ant-[A-Za-z0-9_-]{10,}|xox[abp]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}'

die() { echo "sync.sh: $*" >&2; exit 1; }

# Remove the work-internal plugins from the exported settings.json. On any
# failure the copy is removed, so an unscrubbed file never stays in the store.
scrub_settings() {
    local s="$STORE/settings.json"
    [ -f "$s" ] || return 0
    if jq --argjson drop "$DROP_MARKETPLACES" --arg re "$DROP_PERMISSIONS_RE" '
            def kept($m): ($drop | index($m)) == null;
            (if .enabledPlugins then .enabledPlugins |= with_entries(select((.key | split("@") | last) as $m | kept($m))) else . end)
            | (if .extraKnownMarketplaces then .extraKnownMarketplaces |= with_entries(select(.key as $k | kept($k))) else . end)
            | (if .permissions.allow then .permissions.allow |= map(select(test($re; "i") | not)) else . end)
        ' "$s" > "$s.tmp"; then
        mv -f "$s.tmp" "$s"
    else
        rm -f "$s" "$s.tmp"
        die "could not remove the internal plugins from settings.json, so it was not exported"
    fi
}

# AWS account numbers (12 digits that stand alone) become a placeholder.
scrub_account_numbers() {
    local f
    { grep -rlE '(^|[^0-9])[0-9]{12}($|[^0-9])' "$STORE" 2>/dev/null || true; } | while IFS= read -r f; do
        LC_ALL=C sed -E -i.sedtmp 's/(^|[^0-9])[0-9]{12}($|[^0-9])/\1<aws-account-id>\2/g' "$f"
        rm -f "$f.sedtmp"
        echo "account number removed from: ${f#"$STORE"/}"
    done
}

do_export() {
    command -v rsync >/dev/null 2>&1 || die "export needs rsync"
    command -v jq >/dev/null 2>&1 || die "export needs jq"
    [ -d "$DEST" ] || die "$DEST does not exist"
    mkdir -p "$STORE"
    local ex=() s item f hits
    for s in "${SKIP[@]}"; do ex+=(--exclude "$s"); done
    for item in "${ITEMS[@]}"; do
        if [ -d "$DEST/$item" ]; then
            rsync -a --delete "${ex[@]}" "$DEST/$item/" "$STORE/$item/"
        elif [ -f "$DEST/$item" ]; then
            cp -p "$DEST/$item" "$STORE/$item"
        else
            echo "not found, skipped: $item"
        fi
    done
    scrub_settings
    scrub_account_numbers
    # This machine's home directory -> the marker.
    { grep -rlF "$HOME" "$STORE" 2>/dev/null || true; } | while IFS= read -r f; do
        LC_ALL=C sed -i.sedtmp "s|$HOME|$MARK|g" "$f"
        rm -f "$f.sedtmp"
    done
    hits=$(grep -rlE "$KEY_RE" "$STORE" 2>/dev/null || true)
    if [ -n "$hits" ]; then
        echo "STOP. These exported files hold something that looks like a key:" >&2
        echo "$hits" >&2
        die "move the key to ~/.claude/secrets, export again, and do not commit before that"
    fi
    echo "Exported $(find "$STORE" -type f | wc -l | tr -d ' ') files to $STORE"
}

do_install() {
    [ -d "$STORE" ] || die "nothing to install: run 'export' on the source machine first"
    local stamp src rel dst tmp added=0 replaced=0 same=0
    stamp=$(date +%Y-%m-%d-%H%M%S)
    while IFS= read -r src; do
        rel="${src#"$STORE"/}"
        dst="$DEST/$rel"
        mkdir -p "$(dirname "$dst")"
        tmp="$dst.new.$$"
        if grep -qF "$MARK" "$src"; then
            LC_ALL=C sed "s|$MARK|$HOME|g" "$src" > "$tmp"
        else
            cp "$src" "$tmp"
        fi
        if [ -x "$src" ]; then chmod 755 "$tmp"; else chmod 644 "$tmp"; fi
        if [ -f "$dst" ] && cmp -s "$tmp" "$dst"; then
            rm -f "$tmp"
            same=$((same + 1))
            continue
        fi
        if [ -f "$dst" ]; then
            cp -p "$dst" "$dst.bak-$stamp"
            echo "replaced, old copy kept as $rel.bak-$stamp"
            replaced=$((replaced + 1))
        else
            added=$((added + 1))
        fi
        mv -f "$tmp" "$dst"
    done < <(find "$STORE" -type f | sort)
    echo "Installed into $DEST: $added added, $replaced replaced, $same already the same."
    left_to_do
}

# What a copy cannot bring. Prints only; changes nothing.
left_to_do() {
    local todo=() t
    for t in jq tmux; do
        command -v "$t" >/dev/null 2>&1 || todo+=("Install $t. The hooks and the teammate panes need it.")
    done
    [ -x "$HOME/.local/bin/claude" ] ||
        todo+=("Teammates start through ~/.local/bin/claude, which is missing. Install Claude Code with the native installer.")
    ls "$DEST"/secrets/bedrock-key* >/dev/null 2>&1 ||
        todo+=("Copy your Bedrock key file to ~/.claude/secrets/ by hand, then chmod 600 it. Git does not carry keys.")
    if [ "${#todo[@]}" -gt 0 ]; then
        echo
        echo "Left to do by hand:"
        for t in "${todo[@]}"; do echo "  - $t"; done
    fi
    echo
    echo "Then restart Claude Code. To test the mid-turn message hooks: bash ~/.claude/hooks/tests/cc-hook-suite.sh"
}

case "${1:-}" in
    export)  do_export ;;
    install) do_install ;;
    *) echo "usage: bash $0 export|install" >&2; exit 2 ;;
esac
