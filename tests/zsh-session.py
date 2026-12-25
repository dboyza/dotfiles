#!/usr/bin/env python3
"""Drive a real interactive Zsh through a terminal to check selection keys and WezTerm marks."""

import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

if os.name == "nt" or not shutil.which("zsh"):
    print("Zsh session test skipped: requires Unix and Zsh")
    sys.exit(78)

import pty

REPO = Path(__file__).resolve().parents[1]
SELECT_WORD_LEFT, SELECT_WORD_RIGHT = b"\x1b[1;6D", b"\x1b[1;6C"
SELECT_LEFT, SELECT_RIGHT = b"\x1b[1;2D", b"\x1b[1;2C"
COPY = b"\x1b[99;6u"


# Section: Disposable home and terminal
class ZshSessionTests(unittest.TestCase):
    def start(self, **environment):
        temporary = tempfile.TemporaryDirectory(prefix="dotfiles-zsh-", dir="/tmp")
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name).resolve()
        self.clipboard = self.home / "clipboard"
        helper = self.home / ".local/bin/dotfiles-clipboard"
        helper.parent.mkdir(parents=True)
        helper.write_text(f'#!/bin/sh\ncat >"{self.clipboard}.new" && mv "{self.clipboard}.new" "{self.clipboard}"\n')
        helper.chmod(0o755)
        (self.home / "a b").mkdir()
        env = {"HOME": str(self.home), "ZDOTDIR": str(self.home), "PATH": "/usr/bin:/bin",
               "TERM": "xterm-256color", "LANG": "en_US.UTF-8", "USER": "dotfiles-test", **environment}
        (self.home / ".zshrc").symlink_to(REPO / "zsh/.zshrc")
        master, slave = pty.openpty()
        # -d skips the host's global startup files; compinit must never prompt here.
        self.shell = subprocess.Popen(["zsh", "-d", "-i"], env=env, cwd=self.home, stdin=slave, stdout=slave,
                                      stderr=slave, start_new_session=True)
        os.close(slave)
        self.master, self.output = master, b""
        self.addCleanup(self.stop, self.shell, master)
        self.run_command("print rea''dy", b"ready")

    def stop(self, shell, master):
        # A normal exit lets prompt children finish before their home is removed.
        os.write(master, b"\x15exit\r")
        deadline = time.monotonic() + 5
        while shell.poll() is None and time.monotonic() < deadline:
            if select.select([master], [], [], 0.02)[0]:
                try:
                    os.read(master, 65536)
                except OSError:
                    break  # Linux reports a closed terminal as an error.
        if shell.poll() is None:
            shell.kill()
        shell.wait(timeout=5)
        os.close(master)

    def until(self, predicate, message, timeout=20):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if select.select([self.master], [], [], 0.02)[0]:
                self.output += os.read(self.master, 65536)
            if predicate():
                return
        self.fail(f"{message}; terminal output: {self.output[-600:]!r}")

    def run_command(self, command, expected):
        self.output = b""
        os.write(self.master, command.encode() + b"\r")
        self.until(lambda: expected in self.output, f"{command!r} did not print {expected!r}")

    def copied(self, keys, expected):
        self.clipboard.unlink(missing_ok=True)
        os.write(self.master, b"\x15" + keys + COPY)
        self.until(self.clipboard.exists, "selection was not copied")
        self.assertEqual(self.clipboard.read_text(), expected)

    # Section: Selection keys
    def test_shift_and_control_shift_arrows_select_and_copy(self):
        self.start()
        self.copied(b"alpha beta" + SELECT_WORD_LEFT, "beta")
        self.copied(b"alpha beta" + SELECT_WORD_LEFT * 2, "alpha beta")
        self.copied(b"alpha beta" + SELECT_LEFT * 2, "ta")
        self.copied(b"alpha beta\x1b[H" + SELECT_RIGHT * 3, "alp")
        self.copied(b"alpha beta\x1bOH" + SELECT_WORD_RIGHT, "alpha ")

    # Section: Aliases
    def test_ls_keeps_its_normal_layout_and_colors(self):
        self.start()
        self.run_command("mkdir folder; : >one; : >two; ls; print do''ne", b"done")
        self.assertNotRegex(self.output, rb"(folder\S*|one|two), ", "ls must not print a comma-separated list")
        self.assertRegex(self.output, rb"\x1b\[[0-9;]*34mfolder", "ls must color directories")

    @unittest.skipUnless(sys.platform == "darwin", "gls is only used on macOS")
    def test_ls_prefers_gnu_ls_on_macos(self):
        self.start()
        gls = self.home / ".local/bin/gls"
        gls.write_text('#!/bin/sh\necho "gnu:$*:$LS_COLORS"\n')
        gls.chmod(0o755)
        self.run_command("exec zsh -d -i", b"exec")
        self.run_command("ls folder; print do''ne", b"done")
        self.assertIn(b"gnu:--color=auto folder:di=34:", self.output)

    # Section: Terminal marks
    def test_wezterm_marks_report_prompts_status_directory_and_long_commands(self):
        self.start(WEZTERM_PANE="1")
        self.run_command("false", b"\x1b]133;D;1\x07")
        self.assertIn(b"\x1b]133;C\x07", self.output)
        self.until(lambda: b"\x1b]133;A\x07" in self.output and b"\x1b]133;B\x07" in self.output, "prompt was not marked")
        self.assertNotIn(b"dotfiles_command_done", self.output, "quick commands must not raise an alert")
        self.run_command("cd 'a b'", b"/a%20b\x1b\\")
        self.run_command("_wezterm_alert_after=0", b"SetUserVar=dotfiles_command_done=")

    def test_marks_stay_quiet_inside_multiplexers(self):
        for multiplexer in ("TMUX", "HERDR_PANE_ID"):
            with self.subTest(multiplexer=multiplexer):
                self.start(WEZTERM_PANE="1", **{multiplexer: "test"})
                self.run_command("cd 'a b'; print mo''ved", b"moved")
                self.assertNotIn(b"\x1b]133;", self.output)
                self.assertNotIn(b"\x1b]7;", self.output)


if __name__ == "__main__":
    unittest.main()
