#!/usr/bin/env python3
"""daemon.lua end to end in a stub Rex runtime. Each case builds git checkouts
under an isolated HOME, describes the sessions and the docs-shaped events in a
world file, and runs test/daemon_harness.lua under LUA_BIN (Lua 5.1, default
`lua`). The daemon runs the real detector and the shared label.lua, so a case
reads the final session label.

    LUA_BIN=lua5.1 python3 -m unittest discover -s test
"""

import json
import os
import subprocess
import sys
import unittest

import support

HARNESS = os.path.join(support.ROOT, "test", "daemon_harness.lua")
NERD_GO = ""


class DaemonTest(unittest.TestCase):
    def setUp(self):
        self.work = support.workdir(self, "stack-icon-daemon.")
        self.home = os.path.join(self.work, "home")
        os.makedirs(self.home)
        self.go_app = self.checkout("go-app", "go.mod")
        self.swift_app = self.checkout("swift app+x", "Package.swift")
        self.notes = self.checkout("notes", "README.md")
        self.bin = os.path.join(self.work, "bin")
        os.makedirs(self.bin)
        # The detector runs as `python3` from PATH: make that this interpreter.
        os.symlink(sys.executable, os.path.join(self.bin, "python3"))

    def checkout(self, name, *files):
        folder = support.make_repo(os.path.join(self.work, name))
        for entry in files:
            support.write(os.path.join(folder, entry))
        return folder

    def url(self, tail):
        """A local file:// URL for `tail`, given already percent-encoded, under
        the fixture folder (whose path needs no encoding)."""
        return "file://localhost" + self.work + "/" + tail

    def use_icons(self, name):
        support.write(os.path.join(support.config_dir(self.home), "config.lua"), 'return { icons = "%s" }\n' % name)

    def run_daemon(self, sessions, listed, events=()):
        world = os.path.join(self.work, "world.json")
        with open(world, "w", encoding="utf-8") as handle:
            json.dump({"sessions": sessions, "listed": listed, "events": list(events)}, handle)
        env = support.environment(
            self.home,
            PATH=self.bin + os.pathsep + os.environ.get("PATH", ""),
            STUB_PYTHON=sys.executable,
        )
        done = subprocess.run(
            [os.environ.get("LUA_BIN") or "lua", HARNESS, world],
            cwd=support.ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            timeout=60,
        )
        self.assertEqual(done.returncode, 0, done.stderr.decode("utf-8", "replace"))
        result = json.loads(done.stdout.decode("utf-8"))
        return result["labels"], result["logs"] or []

    def one_session(self, pwd):
        return {"session:one": {"label": "work", "focused": "block:a", "pwd": {"block:a": pwd}}}

    def pwd_changed(self, pwd, block="block:a"):
        return {
            "name": "terminal.pwd_changed",
            "ctx": {"session_id": "session:one", "block_id": block},
            "ev": {"type": "block_event", "pwd": pwd, "owner": {"pid": 42, "name": "zsh"}},
        }

    def test_startup_labels_listed_sessions_with_the_default_nerd_icon(self):
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
        self.assertEqual(labels[-1], {"session:one": NERD_GO + " work"})

    def test_a_created_session_gets_its_icon(self):
        self.use_icons("emoji")
        sessions = {"session:two": {"label": "new", "focused": "block:b", "pwd": {"block:b": self.url("go-app")}}}
        created = {
            "name": "session_created",
            "ctx": {},
            "ev": {"type": "session_created", "session": {"session_id": "session:two", "label": "new"}},
        }
        labels, _ = self.run_daemon(sessions, [], [created])
        self.assertEqual(labels, [{"session:two": "new"}, {"session:two": "🐹 new"}])

    def test_a_terminal_without_a_folder_yet_waits_for_its_report(self):
        self.use_icons("emoji")
        sessions = {"session:one": {"label": "work", "focused": "block:a"}}
        labels, _ = self.run_daemon(sessions, ["session:one"], [self.pwd_changed(self.url("go-app"))])
        self.assertEqual(labels, [{"session:one": "work"}, {"session:one": "🐹 work"}])

    def test_the_focused_terminal_changing_folder_updates_the_icon(self):
        self.use_icons("emoji")
        event = self.pwd_changed(self.url("swift%20app+x"))
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], [event])
        self.assertEqual(labels, [{"session:one": "🐹 work"}, {"session:one": "🍏 work"}])

    def test_percent_escapes_are_decoded_once(self):
        self.use_icons("emoji")
        self.checkout("rust%41", "Cargo.toml")
        event = self.pwd_changed(self.url("rust%2541"))
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], [event])
        self.assertEqual(labels[-1], {"session:one": "🦀 work"})

    def test_a_folder_without_a_match_clears_the_icon(self):
        self.use_icons("emoji")
        event = self.pwd_changed(self.url("notes"))
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], [event])
        self.assertEqual(labels, [{"session:one": "🐹 work"}, {"session:one": "work"}])

    def test_an_unrelated_terminal_leaves_the_label_in_place(self):
        self.use_icons("emoji")
        event = self.pwd_changed(self.url("swift%20app+x"), block="block:background")
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], [event])
        self.assertEqual(labels, [{"session:one": "🐹 work"}, {"session:one": "🐹 work"}])

    def test_unusable_reports_leave_the_label_in_place(self):
        self.use_icons("emoji")
        cases = {
            "nonlocal host": self.url("swift%20app+x").replace("localhost", "elsewhere.example"),
            "bad percent escape": self.url("swift%2"),
            "not a file URL": "https://localhost" + self.swift_app,
            "relative path": "file:swift%20app+x",
            "missing folder": self.url("gone"),
            "missing pwd": None,
        }
        for name, pwd in cases.items():
            with self.subTest(name):
                event = self.pwd_changed(pwd)
                labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], [event])
                self.assertEqual(labels[-1], {"session:one": "🐹 work"})

    def test_an_override_decides_the_icon(self):
        support.write_overrides(self.home, '"go-app" = "🏒"\n')
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
        self.assertEqual(labels[-1], {"session:one": "🏒 work"})

    def test_a_failing_detector_keeps_the_prior_label(self):
        os.remove(os.path.join(self.bin, "python3"))
        support.write(os.path.join(self.bin, "python3"), "#!/bin/sh\necho broken >&2\nexit 1\n")
        os.chmod(os.path.join(self.bin, "python3"), 0o755)
        sessions = {"session:one": {"label": "🐹 work", "focused": "block:a", "pwd": {"block:a": self.url("notes")}}}
        labels, logs = self.run_daemon(sessions, ["session:one"])
        self.assertEqual(labels[-1], {"session:one": "🐹 work"})
        self.assertIn("warn rex-stack-icon: detector failed for " + self.notes + ": broken\n", logs)


if __name__ == "__main__":
    unittest.main()
