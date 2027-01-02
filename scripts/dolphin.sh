#!/usr/bin/env bash
# dolphin.sh - open Dolphin with a blurred copy of the wallpaper as its background
#
# install.sh links this to ~/.local/bin/dolphin, which is found before the real one.
# The image is painted by Dolphin itself because Hyprland has one blur strength for
# everything, so a stronger blur there would change the shell's panels too.

DOLPHIN="${HYPRZEL_DOLPHIN:-/usr/bin/dolphin}"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/illogical-impulse/config.json"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/hyprzel/dolphin"

wall="$(jq -r '.background.wallpaperPath // empty' "$CONFIG" 2>/dev/null)"
case "${wall,,}" in
    *.mp4 | *.webm | *.mkv | *.avi | *.mov) wall="$(jq -r '.background.thumbnailPath // empty' "$CONFIG" 2>/dev/null)" ;;
esac
wall="${wall#file://}"
{ [ -f "$wall" ] && mkdir -p "$CACHE"; } || exec "$DOLPHIN" "$@"

# The screen size apps see, which is the resolution divided by the scale
size="$(hyprctl monitors -j 2>/dev/null | jq -r '.[] | select(.focused)
    | (if .transform % 2 == 1 then [.height, .width] else [.width, .height] end) as [$w, $h]
    | "\($w / .scale | ceil)x\($h / .scale | ceil)"' 2>/dev/null)"
[[ "$size" =~ ^[0-9]+x[0-9]+$ ]] || size=1920x1080

id="$(printf '%s\n' "$wall" "$size" "$(stat -c %Y "$wall")" | sha256sum | cut -c1-16)"
image="$CACHE/$id.png"
if [ ! -f "$image" ]; then
    magick "${wall}[0]" -resize 480x480 -resize "$size^" -gravity center -extent "$size" \
        -blur 0x16 "$CACHE/$id.$$.tmp.png" 2>/dev/null && mv "$CACHE/$id.$$.tmp.png" "$image"
    # Images of wallpapers that are not used anymore
    find "$CACHE" -type f ! -name "$id.*" -mtime +7 -delete
fi
[ -f "$image" ] || exec "$DOLPHIN" "$@"

cat >"$CACHE/$id.qss" <<EOF
DolphinMainWindow {
    background-image: url("$image");
    background-position: center;
    background-repeat: no-repeat;
}
DolphinMainWindow QAbstractScrollArea,
DolphinMainWindow QAbstractScrollArea > QWidget,
DolphinMainWindow QDockWidget,
DolphinMainWindow QDockWidget > QWidget,
DolphinMainWindow QToolBar,
DolphinMainWindow QStatusBar,
DolphinMainWindow DolphinStatusBar,
DolphinMainWindow DolphinUrlNavigator {
    background: transparent;
    border: none;
}
DolphinMainWindow QDialog QAbstractScrollArea,
DolphinMainWindow QDialog QAbstractScrollArea > QWidget {
    background: palette(base);
}
EOF
# Breeze, because styles that make the window see-through hide the image
exec "$DOLPHIN" -style breeze -stylesheet "$CACHE/$id.qss" "$@"
