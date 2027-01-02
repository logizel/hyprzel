# hyprzel

A Hyprland desktop shell built with Quickshell, with colors that follow your wallpaper.

## Showcase

<p align="center">
  <img src="screenshots/sakura.webp" width="49%" alt="Pink theme with a cherry blossom wallpaper">
  <img src="screenshots/wanderer.webp" width="49%" alt="Green theme with a painted meadow wallpaper">
  <img src="screenshots/dusk.webp" width="49%" alt="Pale blue theme with a pink mountain sunset wallpaper">
  <img src="screenshots/lake.webp" width="49%" alt="Teal theme with a mountain lake wallpaper">
  <img src="screenshots/towers.webp" width="49%" alt="Blue theme with an apartment tower wallpaper">
  <img src="screenshots/caryatids.webp" width="49%" alt="Muted teal theme with a Greek statue wallpaper">
  <img src="screenshots/summit.webp" width="49%" alt="Light blue theme with a snowy summit wallpaper">
  <img src="screenshots/alps.webp" width="49%" alt="Cyan theme with an alpine lake wallpaper">
</p>

## Features

- Horizontal or vertical bar, with an optional dock
- App launcher, workspace overview, clipboard history and emoji search
- Desktop widgets, including clocks, weather, calendar, media, notes, to-do and a visualizer
- Left sidebar with AI chat, a translator, media and sports
- Right sidebar with quick toggles, notifications, volume, Wi-Fi and Bluetooth
- Local and online wallpapers, and presets you can save and share
- Screenshots, screen recording, text recognition and on-screen translation
- Settings app for the shell and Hyprland

## Requirements

- Arch Linux or CachyOS
- Hyprland 0.55 or newer

The installer adds the other packages from the official repositories.

## Install

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/logizel/hyprzel/main/install.sh)"
```

This updates your system and replaces your Hyprland config, along with the kitty, fuzzel, fontconfig and KDE/GTK color settings. The installer keeps a copy of the configs it replaces in `~/.local/state/hyprzel/backup`.

When it finishes, log out and start Hyprland again. If your login screen offers both, pick "Hyprland", not "Hyprland (uwsm)".

## Keybinds

| Keys | Action |
| --- | --- |
| Super | Search and launch apps |
| Super + Tab | Workspace overview |
| Super + Enter | Terminal |
| Super + I | Settings |
| Super + A | Left sidebar |
| Super + N | Right sidebar |
| Super + V | Clipboard history |
| Super + Shift + S | Screenshot a region |
| Ctrl + Super + T | Change wallpaper |
| Super + Q | Close window |
| Super + L | Lock |
| Ctrl + Alt + Delete | Session menu |

The full list is in `~/.config/hypr/hyprland/keybinds.lua`.

## Configuration

Most options are in the settings app (Super + I).

Put your own Hyprland config in `~/.config/hypr/custom/`, for example `keybinds.lua` or `rules.lua`. Updates leave those files alone, but replace the main config files in `~/.config/hypr/hyprland/`.

### Neovim colors

If you have Neovim, the installer asks whether it should follow your wallpaper. This uses the [neopywal](https://github.com/RedsXDD/neopywal.nvim) plugin. With lazy.nvim:

```lua
{
    "RedsXDD/neopywal.nvim",
    name = "neopywal",
    lazy = false,
    priority = 1000,
    config = function()
        require("neopywal").setup({ use_palette = "wallust", notify = "warn" })
        vim.cmd.colorscheme("neopywal-dark") -- also for light wallpapers
    end,
}
```

wallust itself is not needed. To turn this on or off later:

```bash
mkdir -p ~/.local/state/hyprzel
echo yes > ~/.local/state/hyprzel/neovim-colors # or no
```

It applies from the next wallpaper change, while terminal colors are turned on in the settings.

## Update

Open settings and press "Update Dots". You can back up your current shell first.

## Uninstall

```bash
bash ~/.config/quickshell/hyprzel/uninstall.sh
```

This restores the configs you had before hyprzel and moves the hyprzel files to a folder in your home directory. Installed packages and your shell settings stay.

## License

[GPL-3.0](LICENSE)

## Credits

- [end-4](https://github.com/end-4) for [dots-hyprland](https://github.com/end-4/dots-hyprland)
- [pctrade](https://github.com/pctrade/) for [end4-pC](https://github.com/pctrade/end4-pC)
