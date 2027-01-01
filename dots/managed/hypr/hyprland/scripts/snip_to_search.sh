#!/usr/bin/env bash
# Fallback for Super+Shift+A when the shell is not running
img=$(mktemp --suffix=.png)
grim -g "$(slurp)" "$img" && bash "$(dirname "$0")/lens-search.sh" "$img"
rm -f "$img"
