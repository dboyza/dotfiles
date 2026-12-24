#!/usr/bin/env python3
"""Check palette regeneration on a disposable copy of its consumer files."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
CONSUMERS = ("starship/starship.toml", "tmux/.tmux.conf", "wezterm/floating-tabs/main.swift", "wezterm/floating-tabs/windows.cs")


class PaletteTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="dotfiles-palette-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        for name in (*CONSUMERS, "theme/palette.json", "scripts/sync-palette.py"):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(REPO / name, self.root / name)

    def sync(self, *options):
        return subprocess.run([sys.executable, "-B", str(self.root / "scripts/sync-palette.py"), *options],
                              capture_output=True, text=True)

    def recolor(self, **colors):
        path = self.root / "theme/palette.json"
        path.write_text(json.dumps({**json.loads(path.read_text()), **colors}))

    def contents(self):
        return {name: (self.root / name).read_text() for name in CONSUMERS}

    def test_check_reports_stale_files_without_writing_and_sync_repairs_them(self):
        before = self.contents()
        self.recolor(subtle="#123456")
        stale = self.sync("--check")
        self.assertNotEqual(stale.returncode, 0)
        for name in CONSUMERS:
            self.assertIn(name, stale.stderr)
        self.assertEqual(self.contents(), before)

        self.assertEqual(self.sync().returncode, 0)
        after = self.contents()
        self.assertIn('subtle = "#123456"', after["starship/starship.toml"])
        self.assertIn('status-style "bg=default,fg=#123456"', after["tmux/.tmux.conf"])
        self.assertIn("srgbRed: 18/255, green: 52/255, blue: 86/255", after["wezterm/floating-tabs/main.swift"])
        self.assertIn("Subtle = Color.FromArgb(18, 52, 86)", after["wezterm/floating-tabs/windows.cs"])
        # Windows reads frame colors as blue, green, red.
        self.assertIn("FrameFocused = 0x563412", after["wezterm/floating-tabs/windows.cs"])
        self.assertEqual(self.sync("--check").returncode, 0)

        # Restoring the color must restore every file, so nothing outside the blocks changed.
        shutil.copy(REPO / "theme/palette.json", self.root / "theme/palette.json")
        self.assertEqual(self.sync().returncode, 0)
        self.assertEqual(self.contents(), before)

    def test_invalid_colors_and_missing_markers_are_rejected(self):
        self.recolor(subtle="#12345G")
        self.assertIn("subtle must be", self.sync().stderr)
        self.recolor(subtle="#123456")
        path = self.root / CONSUMERS[0]
        path.write_text(path.read_text().replace("# END generated palette", ""))
        self.assertIn("missing generated palette markers", self.sync().stderr)


if __name__ == "__main__":
    unittest.main()
