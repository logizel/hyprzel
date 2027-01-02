from __future__ import annotations

import os
import pty
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
COLORS = [f"#0000{index:02X}" for index in range(16)]


class NeovimTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name) / "my home"
        self.bin = self.home / "bin"
        self.bin.mkdir(parents=True)
        nvim = self.bin / "nvim"
        nvim.write_text("#!/bin/bash\n")
        nvim.chmod(0o755)
        self.env = {"HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin", "LANG": "C.UTF-8"}
        self.palette = self.home / ".cache/wallust/colors_neopywal.vim"
        self.answer = self.home / ".local/state/hyprzel/neovim-colors"
        self.scss = self.home / ".local/state/quickshell/user/generated/material_colors.scss"
        self.scss.parent.mkdir(parents=True)
        self.write_colors(COLORS)
        live = self.home / ".config/quickshell/hyprzel"
        live.parent.mkdir(parents=True)
        live.symlink_to(ROOT)
        # Everything except the last line, which starts the installation
        self.installer = (ROOT / "install.sh").read_text().removesuffix('main "$@"\n')
        self.assertNotIn('main "$@"', self.installer)

    def write_colors(self, colors: list[str]) -> None:
        terms = "".join(f"$term{index}: {color};\n" for index, color in enumerate(colors))
        self.scss.write_text(f"$darkmode: True;\n$primary: #EFB5DD;\n{terms}")

    def write_palette(self) -> int:
        return subprocess.run(["bash", str(ROOT / "scripts/colors/neovim.sh")], env=self.env).returncode

    def install(self, typed: str, before: str = "") -> str:
        """Answer the question on a terminal, then run the setup step."""
        script = f"{self.installer}\n{before}\nask_neovim\nset_up_neovim\n"
        pid, fd = pty.fork()
        if pid == 0:
            os.execve("/usr/bin/bash", ["bash", "-c", script], self.env)
        os.write(fd, typed.encode())
        output = b""
        try:
            while chunk := os.read(fd, 4096):
                output += chunk
        except OSError:
            pass
        os.close(fd)
        os.waitpid(pid, 0)
        return output.decode()

    def apply_neovim(self) -> None:
        # Only the functions: the rest of the script writes to every open terminal
        functions = (ROOT / "scripts/colors/applycolor.sh").read_text().split("# Check if terminal theming")[0]
        subprocess.run(["bash", "-c", f"{functions}\napply_neovim"], env=self.env, cwd=ROOT / "scripts/colors", capture_output=True)

    def test_palette_has_the_terminal_colors(self) -> None:
        self.assertEqual(self.write_palette(), 0)
        expected = [f'let background = "{COLORS[0]}"', f'let foreground = "{COLORS[7]}"', f'let cursor = "{COLORS[7]}"']
        expected += [f'let color{index} = "{color}"' for index, color in enumerate(COLORS)]
        self.assertEqual(self.palette.read_text().splitlines(), expected)

    def test_open_windows_keep_watching_the_same_file(self) -> None:
        self.write_palette()
        before = self.palette.stat()
        self.write_palette()
        self.assertEqual(self.palette.stat().st_mtime_ns, before.st_mtime_ns)
        self.write_colors(COLORS[::-1])
        self.write_palette()
        self.assertEqual(self.palette.stat().st_ino, before.st_ino)
        self.assertIn(f'let color0 = "{COLORS[15]}"', self.palette.read_text())

    def test_incomplete_colors_keep_the_old_palette(self) -> None:
        self.write_palette()
        before = self.palette.read_text()
        self.write_colors(COLORS[:5])
        self.assertEqual(self.write_palette(), 1)
        self.scss.unlink()
        self.assertEqual(self.write_palette(), 1)
        self.assertEqual(self.palette.read_text(), before)

    def test_wallpaper_change_only_writes_after_a_yes(self) -> None:
        self.apply_neovim()
        self.assertFalse(self.palette.exists())
        self.answer.parent.mkdir(parents=True)
        for answer, written in (("no\n", False), ("yes\n", True)):
            with self.subTest(answer=answer):
                self.answer.write_text(answer)
                self.apply_neovim()
                self.assertEqual(self.palette.exists(), written)

    def test_installer_yes_and_no(self) -> None:
        self.assertIn("[Y/n]", self.install("n\n"))
        self.assertEqual(self.answer.read_text(), "no\n")
        self.assertFalse(self.palette.exists())
        self.install("\n")
        self.assertEqual(self.answer.read_text(), "yes\n")
        self.assertTrue(self.palette.exists())

    def test_installer_says_when_the_plugin_is_missing(self) -> None:
        self.assertIn("needs the neopywal plugin to", self.install("y\n"))
        config = self.home / ".config/nvim/lua/plugins/colors.lua"
        config.parent.mkdir(parents=True)
        config.write_text('return { "RedsXDD/neopywal.nvim" }\n')
        self.assertNotIn("needs the neopywal plugin to", self.install("y\n"))

    def test_installer_does_not_ask_without_neovim(self) -> None:
        self.assertNotIn("[Y/n]", self.install("", "command() { return 1; }"))
        self.assertFalse(self.answer.exists())

    def test_update_asks_only_once(self) -> None:
        self.assertIn("[Y/n]", self.install("n\n", "UPDATE=true"))
        self.assertNotIn("[Y/n]", self.install("", "UPDATE=true"))


if __name__ == "__main__":
    unittest.main()
