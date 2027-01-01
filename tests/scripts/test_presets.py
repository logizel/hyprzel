from __future__ import annotations

import json
import os
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PRESETS = ROOT / "scripts" / "presets.sh"


class PresetTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / ".config/illogical-impulse/config.json"
        self.local = self.config.parent / "presets"
        self.imported = self.home / ".cache/quickshell/presets_imported"
        self.config.parent.mkdir(parents=True)
        self.config.write_text('{"bar": {"bottom": true}, "apps": {"terminal": "x"}}')

    def run_presets(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["bash", str(PRESETS), *args],
            env={**os.environ, "HOME": str(self.home)}, capture_output=True, text=True,
        )

    def make_zip(self, content: str) -> str:
        path = self.home / "preset.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("mine.json", content)
        return str(path)

    def test_save_keeps_looks_and_description(self) -> None:
        self.assertEqual(self.run_presets("--save", "mine", "nice one").returncode, 0)
        saved = json.loads((self.local / "mine.json").read_text())
        self.assertEqual(saved, {"bar": {"bottom": True}, "_presetMeta": {"description": "nice one"}})

    def test_save_rejects_slash_in_name(self) -> None:
        for name in ("a/b", "../b"):
            self.assertEqual(self.run_presets("--save", name).returncode, 1, name)
        self.assertEqual(list(self.local.glob("*")), [])

    def test_failed_save_keeps_the_old_preset(self) -> None:
        self.assertEqual(self.run_presets("--save", "mine").returncode, 0)
        before = (self.local / "mine.json").read_text()
        self.config.write_text("{broken")
        self.assertEqual(self.run_presets("--save", "mine", "--force").returncode, 1)
        self.assertEqual([p.name for p in self.local.iterdir()], ["mine.json"])
        self.assertEqual((self.local / "mine.json").read_text(), before)

    def test_import_of_broken_preset_fails(self) -> None:
        self.assertEqual(self.run_presets("--import-zip", self.make_zip("{broken")).returncode, 1)
        self.assertEqual(list(self.imported.glob("*.json")), [])

    def test_import_of_file_that_is_not_a_zip_fails(self) -> None:
        path = self.home / "fake.zip"
        path.write_text("not a zip")
        self.assertEqual(self.run_presets("--import-zip", str(path)).returncode, 1)

    def test_import(self) -> None:
        self.assertEqual(self.run_presets("--import-zip", self.make_zip('{"bar": {"bottom": true}}')).returncode, 0)
        saved = json.loads((self.imported / "mine.json").read_text())
        self.assertTrue(saved["bar"]["bottom"])


if __name__ == "__main__":
    unittest.main()
