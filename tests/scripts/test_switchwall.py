from __future__ import annotations

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SWITCHWALL = ROOT / "scripts" / "colors" / "switchwall.sh"

# Every outside program the script may call, so a test run never touches the desktop
STUBS = (
    "hyprctl", "gsettings", "matugen", "notify-send", "pkill", "pgrep", "kitten", "kwriteconfig6",
    "kreadconfig6", "plasma-apply-colorscheme", "dbus-send", "python3", "python", "identify",
    "kdialog", "hyprpicker", "mpvpaper", "ffmpeg",
)


class SwitchwallTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / ".config/illogical-impulse/config.json"
        self.config.parent.mkdir(parents=True)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        for name in STUBS:
            self.stub(self.bin / name, f'echo "{name} $*" >> "$HOME/calls"')
        wrapper = self.home / ".config/matugen/templates/kde/kde-material-you-colors-wrapper.sh"
        wrapper.parent.mkdir(parents=True)
        # Stands in for the real wrapper, which rewrites the Konsole profiles
        self.stub(wrapper, 'echo changed > "$HOME/.local/share/konsole/Mine.profile"')
        self.profile = self.home / ".local/share/konsole/Mine.profile"
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("original\n")
        activate = self.home / "venv/bin/activate"
        activate.parent.mkdir(parents=True)
        activate.write_text("deactivate() { :; }\n")
        (self.home / ".local/state/quickshell/user/generated").mkdir(parents=True)
        self.image = self.home / "wall.png"
        self.image.write_bytes(b"png")

    def stub(self, path: Path, body: str) -> None:
        path.write_text(f"#!/bin/bash\n{body}\n")
        path.chmod(0o755)

    def write_config(self, **theming: bool) -> None:
        self.config.write_text(json.dumps({
            "appearance": {
                "palette": {"type": "scheme-content"},
                "wallpaperTheming": {"enableAppsAndShell": True, "enableQtApps": True, "enableTerminal": False, **theming},
            },
            "background": {"wallpaperPath": "/old.png"},
        }))

    def run_switchwall(self, *args: str) -> subprocess.CompletedProcess:
        env = {
            "HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin:/bin",
            "ILLOGICAL_IMPULSE_VIRTUAL_ENV": str(self.home / "venv"),
        }
        # Background jobs keep the pipes open, so this also waits for them
        return subprocess.run(["bash", str(SWITCHWALL), *args], env=env, capture_output=True, text=True, timeout=30)

    def wallpaper(self) -> str:
        return json.loads(self.config.read_text())["background"]["wallpaperPath"]

    def test_existing_image_is_set(self) -> None:
        self.write_config()
        self.assertEqual(self.run_switchwall("--mode", "dark", "--image", str(self.image)).returncode, 0)
        self.assertEqual(self.wallpaper(), str(self.image))

    def test_missing_image_is_refused(self) -> None:
        self.write_config()
        result = self.run_switchwall("--mode", "dark", "--image", str(self.home / "gone.png"))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.wallpaper(), "/old.png")
        self.assertIn("notify-send", (self.home / "calls").read_text())

    def test_konsole_lock(self) -> None:
        for lock, expected in ((True, "original\n"), (False, "changed\n")):
            with self.subTest(lock=lock):
                self.profile.write_text("original\n")
                self.write_config(lockKonsoleColors=lock)
                self.run_switchwall("--mode", "dark", "--image", str(self.image))
                self.assertEqual(self.profile.read_text(), expected)

    def test_konsole_lock_is_on_when_not_configured(self) -> None:
        self.write_config()
        self.run_switchwall("--mode", "dark", "--image", str(self.image))
        self.assertEqual(self.profile.read_text(), "original\n")


if __name__ == "__main__":
    unittest.main()
