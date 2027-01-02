#!/usr/bin/env bash
# update-dots.sh - replace the installed shell with the latest version
# Usage: update-dots.sh [--backup <name>]
#   --backup   keep the current shell in ~/.config/quickshell/backups/<name>

REPO="https://github.com/logizel/hyprzel.git"
DIR="$HOME/.config/quickshell"
LIVE="$DIR/hyprzel"
TMP="$DIR/hyprzel-tmp"
OLD="$DIR/hyprzel-old"

fail() {
    echo "Error: $1" >&2
    echo "Your current shell was not changed." >&2
    rm -rf "$TMP"
    exit 1
}

# In a function so bash reads all of it before this very folder is replaced
main() {
    local backup=""
    if [ "$1" = "--backup" ]; then
        case "$2" in ""|.*|*/*) fail "invalid backup name: '$2'" ;; esac
        backup="$DIR/backups/$2"
        [ -e "$backup" ] && fail "a backup named '$2' already exists"
    fi

    rm -rf "$TMP"
    git clone "$REPO" "$TMP" || fail "could not download the update"
    [ -f "$TMP/shell.qml" ] || fail "the downloaded update is incomplete"

    rm -rf "$OLD"
    if [ -d "$LIVE" ]; then
        if [ -n "$backup" ]; then
            mkdir -p "$DIR/backups" && mv "$LIVE" "$backup" || fail "could not create the backup"
        else
            mv "$LIVE" "$OLD" || fail "could not replace the current shell"
        fi
    fi
    if ! mv "$TMP" "$LIVE"; then
        [ -d "${backup:-$OLD}" ] && mv "${backup:-$OLD}" "$LIVE"
        fail "could not install the update"
    fi

    # Installed with install.sh: new packages and configs this version needs
    if [ -f "$HOME/.local/state/hyprzel/manifest" ]; then
        bash "$LIVE/install.sh" --update || echo "The shell is updated, but its packages and configs are not." >&2
    fi

    killall qs 2>/dev/null || true
    sleep 0.5
    # Same allocator options as shellCommand in hypr/hyprland/variables.lua
    MALLOC_CONF=thp:never,narenas:4,dirty_decay_ms:3000,muzzy_decay_ms:0 \
        setsid qs -c hyprzel >/tmp/qs.log 2>&1 < /dev/null &
    disown

    rm -rf "$OLD"
    echo "Shell updated."
    [ -n "$backup" ] && echo "Your previous shell is in $backup"
    exit 0
}

main "$@"
