#!/usr/bin/env bash
# neovim.sh - give Neovim the colors of the terminal, through the neopywal plugin
#
# Writes the file neopywal reads with use_palette = "wallust". Open Neovim windows
# watch that file, so it is changed in place and only when the colors are different.

COLORS="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/generated/material_colors.scss"
PALETTE="$HOME/.cache/wallust/colors_neopywal.vim" # neopywal does not use XDG_CACHE_HOME

palette="$(awk -F'[$: ;]+' '
    $2 ~ /^term[0-9]+$/ { color[substr($2, 5)] = $3 }
    END {
        for (i = 0; i < 16; i++) if (color[i] !~ /^#[0-9A-Fa-f]+$/) exit 1
        printf "let background = \"%s\"\nlet foreground = \"%s\"\nlet cursor = \"%s\"\n", color[0], color[7], color[7]
        for (i = 0; i < 16; i++) printf "let color%d = \"%s\"\n", i, color[i]
    }' "$COLORS" 2>/dev/null)" || exit 1

[ "$palette" = "$(cat "$PALETTE" 2>/dev/null)" ] && exit 0
mkdir -p "$(dirname "$PALETTE")" && printf '%s\n' "$palette" >"$PALETTE"
