from __future__ import annotations

import json
import os
import pty
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MONITOR = [{"focused": True, "width": 1920, "height": 1080, "scale": 1.25, "transform": 0}]


class Sandbox(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name) / "my home"
        self.bin = self.home / "bin"
        self.bin.mkdir(parents=True)
        self.env = {"HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin", "LANG": "C.UTF-8"}

    def stub(self, name: str, body: str) -> Path:
        path = self.bin / name
        path.write_text(f"#!/bin/bash\n{body}\n")
        path.chmod(0o755)
        return path


class LauncherTests(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        self.env["HYPRZEL_DOLPHIN"] = str(self.stub("real-dolphin", 'printf "%s\\n" "$@"'))
        self.stub("hyprctl", f"echo '{json.dumps(MONITOR)}'")
        self.cache = self.home / ".cache/hyprzel/dolphin"
        self.wall = self.home / "my wall.png"
        subprocess.run(["magick", "-size", "64x36", "gradient:red-blue", str(self.wall)], check=True)

    def launch(self, *args: str, **background: str) -> list[str]:
        config = self.home / ".config/illogical-impulse/config.json"
        config.parent.mkdir(parents=True, exist_ok=True)
        config.write_text(json.dumps({"background": background}))
        result = subprocess.run([str(ROOT / "scripts/dolphin.sh"), *args], env=self.env, capture_output=True, text=True, check=True)
        return result.stdout.splitlines()

    def test_paints_a_wallpaper_of_the_screen_size(self) -> None:
        args = self.launch("--select", "/a b", wallpaperPath=str(self.wall))
        self.assertEqual(args[:3], ["-style", "breeze", "-stylesheet"])
        self.assertEqual(args[4:], ["--select", "/a b"])
        image = next(self.cache.glob("*.png"))
        self.assertIn(f'url("{image}")', Path(args[3]).read_text())
        size = subprocess.run(["magick", "identify", "-format", "%wx%h", str(image)], capture_output=True, text=True)
        self.assertEqual(size.stdout, "1536x864")

    def test_video_uses_its_thumbnail(self) -> None:
        args = self.launch(wallpaperPath="/video.MP4", thumbnailPath=str(self.wall))
        self.assertIn("-stylesheet", args)

    def test_opens_plain_dolphin_without_a_usable_wallpaper(self) -> None:
        broken = self.home / "broken.png"
        broken.write_text("not an image")
        for path in ("", "/missing.png", str(broken)):
            with self.subTest(path=path):
                self.assertEqual(self.launch("/x", wallpaperPath=path), ["/x"])
        self.assertEqual(list(self.cache.glob("*.tmp.png")), [])


class InstallerTests(Sandbox):
    def setUp(self) -> None:
        super().setUp()
        self.stub("pacman", "exit 0")
        self.link = self.home / ".local/bin/dolphin"
        self.answer = self.home / ".local/state/hyprzel/dolphin-look"
        self.target = self.home / ".config/quickshell/hyprzel/scripts/dolphin.sh"
        # Everything except the last line, which starts the installation
        self.functions = (ROOT / "install.sh").read_text().removesuffix('main "$@"\n')
        self.assertNotIn('main "$@"', self.functions)

    def install(self, typed: str, before: str = "") -> str:
        """Answer the question on a terminal, then run the setup step."""
        script = f"{self.functions}\n{before}\nask_file_manager\nset_up_file_manager\n"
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

    def test_enter_and_yes_turn_it_on(self) -> None:
        for typed in ("\n", "y\n"):
            with self.subTest(typed=typed):
                self.link.unlink(missing_ok=True)
                self.assertIn("[Y/n]", self.install(typed))
                self.assertEqual(os.readlink(self.link), str(self.target))

    def test_no_leaves_dolphin_alone_and_undoes_an_earlier_yes(self) -> None:
        self.install("n\n")
        self.assertFalse(self.link.is_symlink())
        self.install("y\n")
        self.install("n\n")
        self.assertFalse(self.link.is_symlink())

    def test_keeps_a_file_of_the_user(self) -> None:
        self.link.parent.mkdir(parents=True)
        self.link.write_text("mine")
        self.assertIn("already is", self.install("y\n"))
        self.install("n\n")
        self.assertEqual(self.link.read_text(), "mine")

    def test_not_linked_without_dolphin(self) -> None:
        self.stub("pacman", "exit 1")
        self.assertIn("not installed", self.install("y\n"))
        self.assertFalse(self.link.is_symlink())

    def test_yes_option_does_not_ask(self) -> None:
        self.assertNotIn("[Y/n]", self.install("", "ASSUME_YES=true"))
        self.assertTrue(self.link.is_symlink())

    def test_update_asks_only_once(self) -> None:
        self.assertIn("[Y/n]", self.install("n\n", "UPDATE=true"))
        self.assertNotIn("[Y/n]", self.install("", "UPDATE=true"))
        self.assertEqual(self.answer.read_text(), "no\n")

    def test_update_without_a_terminal_leaves_the_question_open(self) -> None:
        script = f"{self.functions}\nUPDATE=true\nask_file_manager\nset_up_file_manager\n"
        subprocess.run(["setsid", "-w", "bash", "-c", script], env=self.env, stdin=subprocess.DEVNULL, capture_output=True, timeout=20)
        self.assertFalse(self.answer.exists())
        self.assertFalse(self.link.is_symlink())

    def test_uninstall_removes_only_our_link(self) -> None:
        uninstall = ["bash", str(ROOT / "uninstall.sh"), "--yes"]
        manifest = self.answer.parent / "manifest"
        self.install("y\n")
        manifest.write_text("")
        subprocess.run(uninstall, env=self.env, check=True, capture_output=True)
        self.assertFalse(self.link.is_symlink())

        self.link.write_text("mine")
        manifest.parent.mkdir(parents=True)
        manifest.write_text("")
        subprocess.run(uninstall, env=self.env, capture_output=True)
        self.assertEqual(self.link.read_text(), "mine")


if __name__ == "__main__":
    unittest.main()
