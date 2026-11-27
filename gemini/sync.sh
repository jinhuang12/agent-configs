#!/bin/bash
# Carry the portable part of ~/.gemini/config between machines.
#
#   bash gemini/sync.sh export    this machine's ~/.gemini/config  ->  gemini/config/
#   bash gemini/sync.sh install   gemini/config/                   ->  this machine's ~/.gemini/config
#
# export writes the home directory as __HOME__, and install writes the new
# machine's home directory back.
#
# install only adds and replaces files. Before it replaces a file it saves the
# old one beside it as <name>.bak-<time>. It never deletes anything.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STORE="$HERE/config"
DEST="$HOME/.gemini/config"
MARK="__HOME__"

# What travels: the global AGENTS.md rules. Plugins, skills, MCP servers,
# CLI settings.json, and sessions stay behind on purpose: set those up again by hand.
ITEMS=(AGENTS.md)
# Left behind even inside any directory items added later.
SKIP=(.DS_Store '*.bak*' __pycache__)
# A file that matches is a key, not a setting. export stops when it finds one.
KEY_RE='ABSK[A-Za-z0-9+/=]{20,}|bedrock-api-key-[A-Za-z0-9]{10,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY|sk-ant-[A-Za-z0-9_-]{10,}|AIza[0-9A-Za-z_-]{35}|xox[abp]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}'

die() { echo "sync.sh: $*" >&2; exit 1; }

do_export() {
    [ -d "$DEST" ] || die "$DEST does not exist"
    mkdir -p "$STORE"
    local ex=() s item f hits
    for s in "${SKIP[@]}"; do ex+=(--exclude "$s"); done
    for item in "${ITEMS[@]}"; do
        if [ -d "$DEST/$item" ]; then
            command -v rsync >/dev/null 2>&1 || die "export needs rsync for directory $item"
            rsync -a --delete "${ex[@]}" "$DEST/$item/" "$STORE/$item/"
        elif [ -f "$DEST/$item" ]; then
            cp -p "$DEST/$item" "$STORE/$item"
        else
            echo "not found, skipped: $item"
        fi
    done
    # This machine's home directory -> the marker.
    { grep -rlF "$HOME" "$STORE" 2>/dev/null || true; } | while IFS= read -r f; do
        LC_ALL=C sed -i.sedtmp "s|$HOME|$MARK|g" "$f"
        rm -f "$f.sedtmp"
    done
    hits=$(grep -rlE "$KEY_RE" "$STORE" 2>/dev/null || true)
    if [ -n "$hits" ]; then
        echo "STOP. These exported files hold something that looks like a key:" >&2
        echo "$hits" >&2
        die "remove the key, export again, and do not commit before that"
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
    command -v agy >/dev/null 2>&1 ||
        todo+=("Install Antigravity CLI (agy).")
    [ -d "$DEST/plugins/pave-init" ] ||
        todo+=("Install the pave-init plugin from your pave checkout: agy plugin install ./antigravity")
    if [ "${#todo[@]}" -gt 0 ]; then
        echo
        echo "Left to do by hand:"
        for t in "${todo[@]}"; do echo "  - $t"; done
    fi
    echo
    echo "Then start a new agy session to pick up AGENTS.md."
}

case "${1:-}" in
    export)  do_export ;;
    install) do_install ;;
    *) echo "usage: bash $0 export|install" >&2; exit 2 ;;
esac
