#!/usr/bin/env bash
# install.sh - install hyprzel on Arch Linux or CachyOS
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/logizel/hyprzel/main/install.sh)"
#
# Options:
#   --yes      do not ask before starting
#   --update   only bring packages and configs up to date (used by "Update Dots")
#
# What happens to configs, by folder in dots/:
#   managed/   replaced on every update
#   seed/      written once, then left to the shell and the user
#   optional/  only written when there is no such file yet
# Files that were there before are kept in ~/.local/state/hyprzel/backup.

REPO="${HYPRZEL_REPO:-https://github.com/logizel/hyprzel.git}"
MIN_HYPRLAND="0.55"

CONFIG_HOME="$HOME/.config"
LIVE="$CONFIG_HOME/quickshell/hyprzel"
STATE="$HOME/.local/state/hyprzel"
BACKUP="$STATE/backup"
MANIFEST="$STATE/manifest" # kind <tab> sha256 <tab> path below ~/.config
VENV="$HOME/.local/state/quickshell/.venv"
DOLPHIN_LINK="$HOME/.local/bin/dolphin"
DOLPHIN_ANSWER="$STATE/dolphin-look" # yes or no
NEOVIM_ANSWER="$STATE/neovim-colors" # yes or no, also read by applycolor.sh

FONT_URL="https://raw.githubusercontent.com/end-4/google-sans-flex/251aa5abd30496368f634e54ce2a508fe5a2fdfa/GoogleSansFlex-VariableFont_GRAD%2CROND%2Copsz%2Cslnt%2Cwdth%2Cwght.ttf"
FONT_SHA="2510a8b7a24beb1fe8163e9a49813ccfe96b5453444b9443d42665ca4fa320c9"
CURSOR_URL="https://github.com/ful1e5/Bibata_Cursor/releases/download/v2.0.7/Bibata-Modern-Classic.tar.xz"
CURSOR_SHA="7d3495864e5bbef02f5e77de760b2905903b63c71495a78ef6306d19a3b556d8"

ASSUME_YES=false
CONFIRMED=false
UPDATE=false
PROBLEMS=()

step() { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
problem() {
    printf '\033[1;33m    ! %s\033[0m\n' "$*"
    PROBLEMS+=("$*")
}
die() {
    printf '\n\033[1;31mError:\033[0m %s\n' "$1" >&2
    shift
    [ $# -gt 0 ] && printf '%s\n' "$@" >&2
    exit 1
}
confirm() {
    $ASSUME_YES && return 0
    local answer
    read -r -p "$1 [Y/n] " answer </dev/tty || return 1
    case "${answer,,}" in "" | y | yes) return 0 ;; *) return 1 ;; esac
}
sha() { sha256sum "$1" | cut -d' ' -f1; }

check_system() {
    [ "$(id -u)" -ne 0 ] || die "Run this as your normal user, not as root. It asks for your password when needed."
    local id
    id="$(. /etc/os-release 2>/dev/null && printf '%s' "$ID")"
    case "$id" in
        arch | cachyos) ;;
        *) die "hyprzel supports Arch Linux and CachyOS for now. This system is '${id:-unknown}'." ;;
    esac
    command -v sudo >/dev/null || die "sudo is needed to install packages."
}

show_plan() {
    cat <<EOF

  hyprzel installer

  This will:
    - update your system and install the packages hyprzel needs
      (sudo pacman -Syu, official repositories only)
    - put the shell in ~/.config/quickshell/hyprzel
    - replace your Hyprland config, and the kitty, fuzzel, fontconfig and
      KDE/GTK color settings
    - keep a copy of everything it replaces in ~/.local/state/hyprzel/backup

  Your screen layout and keyboard language are kept if they can be read.
  Close other apps first if you have unsaved work.

EOF
}

# --- Packages ---------------------------------------------------------------

packages() { sed -n "/^\[$1\]/,/^\[/p" "$LIVE/dots/packages.txt" | grep -vE '^(\[|#|$)'; }

# Prints what is not installed. Counts packages that provide the same thing.
missing() { packages "$1" | xargs -r pacman -T; }

install_packages() {
    step "Installing packages"
    local required extra pkg
    mapfile -t required < <(missing required)
    mapfile -t extra < <(missing extra)

    if [ ${#required[@]} -eq 0 ] && [ ${#extra[@]} -eq 0 ]; then
        info "Everything is already installed."
        return
    fi
    if $UPDATE; then
        # Extra packages that were skipped before would ask again on every update
        [ ${#required[@]} -eq 0 ] && return
        info "This version needs: ${required[*]}"
        confirm "    Update the system and install them?" || { problem "Not installed: ${required[*]}"; return; }
    fi

    # A full upgrade, because Arch does not support installing onto an outdated system
    if ! sudo pacman -Syu --needed --noconfirm "${required[@]}"; then
        $UPDATE && { problem "Could not install: ${required[*]}"; return; }
        die "The packages could not be installed (see above)." "None of your configs were changed."
    fi

    [ ${#extra[@]} -eq 0 ] && return
    if ! sudo pacman -S --needed --noconfirm "${extra[@]}"; then
        for pkg in "${extra[@]}"; do
            sudo pacman -S --needed --noconfirm "$pkg" >/dev/null 2>&1 || problem "Optional package not installed: $pkg"
        done
    fi
}

check_hyprland() {
    local version
    version="$(pacman -Q hyprland 2>/dev/null | cut -d' ' -f2)"
    [ -n "$version" ] || version="$(hyprctl version -j 2>/dev/null | jq -r '.version // empty')"
    if [ -n "$version" ] && [ "$(vercmp "$version" "$MIN_HYPRLAND")" -lt 0 ]; then
        die "hyprzel needs Hyprland $MIN_HYPRLAND or newer, and this is $version." "None of your configs were changed."
    fi
}

# --- Fonts, cursor and Python -----------------------------------------------

download() { # url sha256 target
    curl -fsSL --retry 3 -o "$3" "$1" && [ "$(sha "$3")" = "$2" ] && return
    rm -f "$3"
    return 1
}

install_fonts() {
    step "Installing the font and cursor"
    local tmp dir
    tmp="$(mktemp -d)"
    if fc-list | grep -qi "Google Sans Flex"; then
        info "Google Sans Flex is already installed."
    elif download "$FONT_URL" "$FONT_SHA" "$tmp/font.ttf"; then
        dir="$HOME/.local/share/fonts/google-sans-flex"
        mkdir -p "$dir" && mv "$tmp/font.ttf" "$dir/GoogleSansFlex.ttf" && fc-cache "$dir"
        info "Installed Google Sans Flex."
    else
        problem "Could not download the Google Sans Flex font. Another font is used until you run this again."
    fi

    if [ -d /usr/share/icons/Bibata-Modern-Classic ] || [ -d "$HOME/.local/share/icons/Bibata-Modern-Classic" ]; then
        info "The Bibata cursor is already installed."
    elif download "$CURSOR_URL" "$CURSOR_SHA" "$tmp/cursor.tar.xz"; then
        mkdir -p "$HOME/.local/share/icons" && tar -xf "$tmp/cursor.tar.xz" -C "$HOME/.local/share/icons"
        info "Installed the Bibata cursor."
    else
        problem "Could not download the Bibata cursor."
    fi
    rm -rf "$tmp"
}

install_python() {
    step "Setting up the Python environment"
    local wanted="$LIVE/dots/requirements.txt" stamp="$VENV/hyprzel-requirements"
    if cmp -s "$wanted" "$stamp"; then
        info "Already up to date."
        return
    fi
    # opencv and numpy have no ready-made builds for the newest Python versions
    if { [ -x "$VENV/bin/python" ] || uv venv --quiet --python 3.12 "$VENV"; } &&
        uv pip install --quiet --python "$VENV/bin/python" -r "$wanted"; then
        cp "$wanted" "$stamp"
        info "Done."
    else
        problem "The Python environment is incomplete, so colors will not follow the wallpaper. Run this again to retry."
    fi
}

# --- Configs ----------------------------------------------------------------

recorded() { awk -F'\t' -v p="$1" -v f="$2" '$3 == p { print $f; exit }' "$MANIFEST" 2>/dev/null; }

record() { # kind path
    local tmp
    tmp="$(mktemp "$STATE/manifest.XXXXXX")"
    awk -F'\t' -v p="$2" '$3 != p' "$MANIFEST" 2>/dev/null >"$tmp"
    printf '%s\t%s\t%s\n' "$1" "$(sha "$CONFIG_HOME/$2")" "$2" >>"$tmp"
    mv "$tmp" "$MANIFEST"
}

# Keep what the user had before hyprzel. Later runs never overwrite that copy.
save_original() {
    { [ -e "$CONFIG_HOME/$1" ] || [ -L "$CONFIG_HOME/$1" ]; } || return 0
    [ -e "$BACKUP/$1" ] && return 0
    mkdir -p "$(dirname "$BACKUP/$1")" && cp -aL "$CONFIG_HOME/$1" "$BACKUP/$1" ||
        die "Could not back up ~/.config/$1, so it was not replaced."
}

put_file() { # kind source path
    local target="$CONFIG_HOME/$3"
    mkdir -p "$(dirname "$target")" || return 1
    rm -f "$target"
    cp -p "$2" "$target" && record "$1" "$3"
}

install_configs() {
    step "Installing configs"
    local file path target known changed
    mkdir -p "$BACKUP"
    [ -f "$MANIFEST" ] || : >"$MANIFEST"
    changed="$STATE/changed-$(date +%Y%m%d-%H%M%S)"

    while IFS= read -r -d '' file; do
        path="${file#"$LIVE/dots/managed/"}"
        target="$CONFIG_HOME/$path"
        known="$(recorded "$path" 2)"
        if [ -e "$target" ]; then
            cmp -s "$file" "$target" && [ -n "$known" ] && continue
            if [ -z "$known" ]; then
                save_original "$path"
            elif [ "$(sha "$target")" != "$known" ]; then
                mkdir -p "$(dirname "$changed/$path")" && cp -pL "$target" "$changed/$path"
            fi
        fi
        put_file managed "$file" "$path" || problem "Could not write ~/.config/$path"
    done < <(find "$LIVE/dots/managed" -type f -print0)

    # Files of an older version that are not used anymore
    while IFS=$'\t' read -r _ known path; do
        [ -e "$LIVE/dots/managed/$path" ] && continue
        target="$CONFIG_HOME/$path"
        [ -f "$target" ] && [ "$(sha "$target")" = "$known" ] && rm -f "$target"
        sed -i "\|\t$path\$|d" "$MANIFEST"
    done < <(grep -P '^managed\t' "$MANIFEST")

    while IFS= read -r -d '' file; do
        path="${file#"$LIVE/dots/seed/"}"
        [ -n "$(recorded "$path" 2)" ] && continue
        $UPDATE && [ -e "$CONFIG_HOME/$path" ] && continue
        save_original "$path"
        put_file seed "$file" "$path" || problem "Could not write ~/.config/$path"
    done < <(find "$LIVE/dots/seed" -type f -print0)

    while IFS= read -r -d '' file; do
        path="${file#"$LIVE/dots/optional/"}"
        { [ -e "$CONFIG_HOME/$path" ] || [ -n "$(recorded "$path" 2)" ]; } && continue
        put_file optional "$file" "$path" || problem "Could not write ~/.config/$path"
    done < <(find "$LIVE/dots/optional" -type f -print0)

    [ -d "$changed" ] && info "Your edits to replaced files are in $changed"
    info "Done."
}

# The color script overwrites these, and an old hyprland.conf would be confusing next to hyprland.lua
save_others() {
    local path
    # On a second run the gtk files are the generated ones, not the user's
    [ -f "$MANIFEST" ] || for path in gtk-3.0/gtk.css gtk-4.0/gtk.css; do save_original "$path"; done
    save_original hypr/hyprland.conf
    rm -f "$CONFIG_HOME/hypr/hyprland.conf"
}

# Read before the old Hyprland config is replaced
read_current_setup() {
    KB_LAYOUT="" KB_VARIANT="" MONITORS=""
    if [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ] && hyprctl version >/dev/null 2>&1; then
        KB_LAYOUT="$(hyprctl getoption input:kb_layout -j 2>/dev/null | jq -r '.str // empty' 2>/dev/null)"
        KB_VARIANT="$(hyprctl getoption input:kb_variant -j 2>/dev/null | jq -r '.str // empty' 2>/dev/null)"
        MONITORS="$(hyprctl monitors -j 2>/dev/null | jq -r '.[] | "hl.monitor({\n    output = \(.name | tojson),\n    mode = \"\(.width)x\(.height)@\(.refreshRate * 100 | round / 100)\",\n    position = \"\(.x)x\(.y)\",\n    scale = \(.scale * 1000000 | round / 1000000),\n    transform = \(.transform),\n})"' 2>/dev/null)"
    elif command -v localectl >/dev/null; then
        KB_LAYOUT="$(localectl status 2>/dev/null | sed -n 's/^ *X11 Layout: *//p')"
        KB_VARIANT="$(localectl status 2>/dev/null | sed -n 's/^ *X11 Variant: *//p')"
    fi
    [[ "$KB_LAYOUT" =~ ^[a-z,]+$ ]] || KB_LAYOUT=""
    [[ "$KB_VARIANT" =~ ^[A-Za-z0-9_,-]+$ ]] || KB_VARIANT=""
}

keep_current_setup() {
    local overrides="$CONFIG_HOME/hypr/hyprland/shellOverrides/main.lua"
    local shell_config="$CONFIG_HOME/illogical-impulse/config.json"
    if [ -n "$KB_LAYOUT" ] && [ "$KB_LAYOUT" != "us" ]; then
        sed -i "s/kb_layout = \"us\"/kb_layout = \"$KB_LAYOUT\"/" "$overrides"
        [ -n "$KB_VARIANT" ] && echo "hl.config({ input = { kb_variant = \"$KB_VARIANT\" } })" >>"$overrides"
        if [ ! -e "$shell_config" ]; then
            mkdir -p "$(dirname "$shell_config")"
            jq -n --arg layout "$KB_LAYOUT" '{hyprland: {input: {kbLayout: $layout}}}' >"$shell_config"
        fi
        info "Keyboard layout: $KB_LAYOUT ${KB_VARIANT}"
    fi
    if [ -n "$MONITORS" ] && [ ! -e "$CONFIG_HOME/hypr/monitors.lua" ]; then
        printf '%s\n' "$MONITORS" >"$CONFIG_HOME/hypr/monitors.lua"
        record optional hypr/monitors.lua
        info "Kept your screen layout."
    fi
}

# --- File manager -----------------------------------------------------------

# Asked before the packages, so the rest can run unattended
ask_file_manager() {
    if $UPDATE; then
        # Only once, for installs from before this question existed
        [ -f "$DOLPHIN_ANSWER" ] && return
        { : </dev/tty; } 2>/dev/null || return
    fi
    local answer=no
    printf '\n  The file manager (Dolphin) can show a blurred copy of your wallpaper as\n  its background. This only changes Dolphin.\n\n'
    confirm "Do you want your file manager to look like this?" && answer=yes
    mkdir -p "$STATE" && echo "$answer" >"$DOLPHIN_ANSWER"
}

is_our_dolphin() { [ "$(readlink "$DOLPHIN_LINK")" = "$LIVE/scripts/dolphin.sh" ]; }

set_up_file_manager() {
    if [ "$(cat "$DOLPHIN_ANSWER" 2>/dev/null)" != yes ]; then
        is_our_dolphin && rm -f "$DOLPHIN_LINK"
        return
    fi
    is_our_dolphin && return
    step "Setting up the file manager"
    if ! pacman -Q dolphin >/dev/null 2>&1; then
        problem "Dolphin is not installed, so its background was not set up. Install it and run this again."
    elif [ -e "$DOLPHIN_LINK" ] || [ -L "$DOLPHIN_LINK" ]; then
        problem "There already is a ~/.local/bin/dolphin, so the Dolphin background was not set up."
    elif mkdir -p "$(dirname "$DOLPHIN_LINK")" && ln -s "$LIVE/scripts/dolphin.sh" "$DOLPHIN_LINK"; then
        info "Done."
    else
        problem "Could not write ~/.local/bin/dolphin"
    fi
}

# --- Neovim -----------------------------------------------------------------

ask_neovim() {
    command -v nvim >/dev/null || return
    if $UPDATE; then
        [ -f "$NEOVIM_ANSWER" ] && return
        { : </dev/tty; } 2>/dev/null || return
    fi
    local answer=no
    printf '\n  Neovim can follow the colors of your wallpaper. This needs the neopywal\n  plugin in your Neovim config, which is not changed by this installer.\n\n'
    confirm "Do you want Neovim to follow your wallpaper?" && answer=yes
    mkdir -p "$STATE" && echo "$answer" >"$NEOVIM_ANSWER"
}

set_up_neovim() {
    [ "$(cat "$NEOVIM_ANSWER" 2>/dev/null)" = yes ] || return
    # Without colors yet, the first wallpaper change does this
    bash "$LIVE/scripts/colors/neovim.sh"
    grep -Rqs neopywal "$CONFIG_HOME/nvim" ||
        problem "Neovim needs the neopywal plugin to follow your wallpaper. The README shows how to add it."
}

# --- System setup -----------------------------------------------------------

set_up_system() {
    step "Setting up services"
    local group groups=()
    for group in video input i2c; do
        getent group "$group" >/dev/null && ! id -nG "$USER" | grep -qw "$group" && groups+=("$group")
    done
    if [ ${#groups[@]} -gt 0 ]; then
        sudo usermod -aG "$(IFS=,; echo "${groups[*]}")" "$USER" || problem "Could not add you to the groups: ${groups[*]}"
    fi
    if pacman -Q ddcutil >/dev/null 2>&1 && [ ! -e /etc/modules-load.d/i2c-dev.conf ]; then
        echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf >/dev/null
    fi

    if [ -d /run/systemd/system ]; then
        sudo systemctl enable --now bluetooth >/dev/null 2>&1 || problem "Could not start Bluetooth."
        if ! systemctl is-enabled --quiet NetworkManager 2>/dev/null; then
            # Two network services at once would fight over the connection
            if systemctl is-active --quiet systemd-networkd iwd dhcpcd connman 2>/dev/null; then
                problem "Another network service is running, so NetworkManager was not enabled. The Wi-Fi panel needs it."
            else
                sudo systemctl enable --now NetworkManager >/dev/null 2>&1 || problem "Could not start NetworkManager."
            fi
        fi
        [ -f /usr/lib/systemd/user/ydotool.service ] && systemctl --user enable ydotool >/dev/null 2>&1
    fi

    xdg-user-dirs-update 2>/dev/null
    local interface=org.gnome.desktop.interface
    gsettings set $interface color-scheme prefer-dark
    gsettings set $interface gtk-theme adw-gtk3-dark
    gsettings set $interface icon-theme breeze-dark
    gsettings set $interface cursor-theme Bibata-Modern-Classic
    gsettings set $interface font-name "Google Sans Flex 11"
    gsettings set $interface monospace-font-name "JetBrainsMono Nerd Font 11"
    info "Done."
}

# --- Main -------------------------------------------------------------------

fetch_shell() {
    step "Downloading hyprzel"
    command -v git >/dev/null || sudo pacman -Syu --needed --noconfirm git || die "git could not be installed."
    if [ -d "$LIVE/.git" ]; then
        git -C "$LIVE" pull --ff-only || die "Could not update the existing copy in $LIVE." \
            "If you changed files there, move that folder away and run this again."
        return
    fi
    local old=""
    if [ -e "$LIVE" ]; then
        old="$LIVE.old-$(date +%Y%m%d-%H%M%S)"
        mv "$LIVE" "$old" || die "Could not move $LIVE away."
        info "Moved the existing folder to $old"
    fi
    mkdir -p "$(dirname "$LIVE")"
    if ! git clone --depth 1 "$REPO" "$LIVE"; then
        [ -n "$old" ] && mv "$old" "$LIVE"
        die "Could not download hyprzel." "Nothing was changed."
    fi
}

finish() {
    if $UPDATE; then
        [ ${#PROBLEMS[@]} -eq 0 ] || { printf '\nNeeds your attention:\n'; printf '  - %s\n' "${PROBLEMS[@]}"; }
        return
    fi
    printf '\n\033[1;32mhyprzel is installed.\033[0m\n'
    if [ ${#PROBLEMS[@]} -gt 0 ]; then
        printf '\nNeeds your attention:\n'
        printf '  - %s\n' "${PROBLEMS[@]}"
    fi
    cat <<EOF

Next: log out (or restart) and start Hyprland again.
If your login screen offers it, pick "Hyprland", not "Hyprland (uwsm)".

  Super + I       settings
  Super + Enter   terminal

To undo this later: bash ~/.config/quickshell/hyprzel/uninstall.sh
EOF
}

main() {
    local arg
    for arg in "$@"; do
        case "$arg" in
            --yes) ASSUME_YES=true ;;
            --update) UPDATE=true ;;
            --confirmed) CONFIRMED=true ;;
            *) die "Unknown option: $arg" ;;
        esac
    done

    check_system
    if $UPDATE; then
        [ -f "$MANIFEST" ] || die "hyprzel was not installed with this installer, so there is nothing to update here."
        ask_file_manager
        ask_neovim
        install_packages
        install_python
        install_configs
        set_up_file_manager
        set_up_neovim
        finish
        return
    fi

    if ! $CONFIRMED; then
        show_plan
        confirm "Continue?" || die "Cancelled. Nothing was changed."
        fetch_shell
        # Continue with the downloaded version, which has the config files next to it
        exec bash "$LIVE/install.sh" --confirmed $($ASSUME_YES && echo --yes)
    fi

    ask_file_manager
    ask_neovim
    install_packages
    check_hyprland
    install_fonts
    install_python
    read_current_setup
    save_others
    install_configs
    keep_current_setup
    set_up_file_manager
    set_up_neovim
    set_up_system
    finish
}

main "$@"
