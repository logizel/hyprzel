#!/usr/bin/env bash
# uninstall.sh - put back the configs from before hyprzel
#
# Nothing is deleted: the hyprzel files are moved to ~/hyprzel-removed-<date>.
# Packages and your shell settings (~/.config/illogical-impulse) are left alone.

CONFIG_HOME="$HOME/.config"
LIVE="$CONFIG_HOME/quickshell/hyprzel"
STATE="$HOME/.local/state/hyprzel"
REMOVED="$HOME/hyprzel-removed-$(date +%Y%m%d-%H%M%S)"

fail() {
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

# In a function so bash reads all of it before this very folder is moved
main() {
    [ -f "$STATE/manifest" ] || fail "hyprzel was not installed with its installer, so there is nothing to undo."

    echo "This removes hyprzel and puts back your configs from before it."
    echo "The hyprzel files are moved to $REMOVED"
    if [ "$1" != "--yes" ]; then
        local answer
        read -r -p "Continue? [y/N] " answer
        case "${answer,,}" in y | yes) ;; *) echo "Cancelled."; exit 0 ;; esac
    fi

    mkdir -p "$REMOVED/config" || fail "could not create $REMOVED"
    local path
    while IFS=$'\t' read -r _ _ path; do
        [ -e "$CONFIG_HOME/$path" ] || continue
        mkdir -p "$(dirname "$REMOVED/config/$path")" && mv "$CONFIG_HOME/$path" "$REMOVED/config/$path" ||
            fail "could not move ~/.config/$path"
    done <"$STATE/manifest"

    # Written by the color script, not by the installer
    for path in gtk-3.0/gtk.css gtk-4.0/gtk.css; do
        [ -e "$CONFIG_HOME/$path" ] || continue
        mkdir -p "$(dirname "$REMOVED/config/$path")" && mv "$CONFIG_HOME/$path" "$REMOVED/config/$path"
    done

    if [ -d "$STATE/backup" ]; then
        cp -a "$STATE/backup/." "$CONFIG_HOME/" || fail "could not restore the backup in $STATE/backup"
    fi
    find "$CONFIG_HOME/hypr" "$CONFIG_HOME/matugen" -type d -empty -delete 2>/dev/null

    # The Dolphin background. A file of the user's own with that name stays.
    [ "$(readlink "$HOME/.local/bin/dolphin")" = "$LIVE/scripts/dolphin.sh" ] && rm -f "$HOME/.local/bin/dolphin"

    [ -d "$LIVE" ] && mv "$LIVE" "$REMOVED/shell"
    mv "$STATE" "$REMOVED/state"

    echo
    echo "Done. Log out and start Hyprland again."
    [ -e "$CONFIG_HOME/hypr/hyprland.conf" ] || [ -e "$CONFIG_HOME/hypr/hyprland.lua" ] ||
        echo "You had no Hyprland config before, so Hyprland creates a default one."
    exit 0
}

main "$@"
