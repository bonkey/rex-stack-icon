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

    def use_config(self, text):
        support.write(os.path.join(support.config_dir(self.home), "config.lua"), text)

    def use_icons(self, name):
        self.use_config('return { icons = "%s" }\n' % name)

    def run_daemon(self, sessions, listed, events=(), exec_stub=None):
        world = os.path.join(self.work, "world.json")
        payload = {"sessions": sessions, "listed": listed, "events": list(events)}
        if exec_stub is not None:
            payload["exec"] = exec_stub
        with open(world, "w", encoding="utf-8") as handle:
            json.dump(payload, handle)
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
        events = [
            self.pwd_changed(self.url("swift%20app+x").replace("localhost", "elsewhere.example")),
            self.pwd_changed(self.url("swift%2")),
            self.pwd_changed("https://localhost" + self.swift_app),
            self.pwd_changed("file:swift%20app+x"),
            self.pwd_changed(self.url("gone")),
            self.pwd_changed(None),
        ]
        labels, _ = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"], events)
        self.assertEqual(labels, [{"session:one": "🐹 work"}] * 7)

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

    def test_an_unknown_icon_set_falls_back_to_nerd_and_is_logged(self):
        self.use_icons("runes")
        labels, logs = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
        self.assertEqual(labels[-1], {"session:one": NERD_GO + " work"})
        self.assertIn('icons = "runes" is not one of emoji, nerd; using "nerd"', "\n".join(logs))

    def test_an_unparsable_override_line_is_logged(self):
        overrides = support.write_overrides(self.home, "not a line\n")
        _, logs = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
        self.assertIn("ignoring " + overrides + ": cannot parse line: not a line", "\n".join(logs))

    def test_a_malformed_config_falls_back_to_the_default_icon_and_warns(self):
        cases = [
            ("local broken =\n", "cannot read config: "),
            ("error('boom')\n", "cannot read config: "),
        ]
        for config, warning in cases:
            with self.subTest(config=config):
                self.use_config(config)
                labels, logs = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
                self.assertEqual(labels[-1], {"session:one": NERD_GO + " work"})
                self.assertTrue(any(warning in line for line in logs), logs)

    def test_a_config_with_the_wrong_shape_falls_back_to_the_default_icon_and_warns(self):
        cases = [
            ('return "nope"\n', "warn rex-stack-icon: options must be a table"),
            ("return { icons = 5 }\n", "warn rex-stack-icon: icons must be a string"),
        ]
        for config, warning in cases:
            with self.subTest(config=config):
                self.use_config(config)
                labels, logs = self.run_daemon(self.one_session(self.url("go-app")), ["session:one"])
                self.assertEqual(labels[-1], {"session:one": NERD_GO + " work"})
                self.assertIn(warning, logs)

    def test_a_hostname_failure_warns_and_still_labels_sessions(self):
        cases = [
            (
                {"ok": False, "stdout": "", "stderr": "hostname: command not found\n"},
                "warn rex-stack-icon: cannot resolve the machine hostname: hostname: command not found",
            ),
            (
                {"ok": True, "stdout": "", "stderr": ""},
                "warn rex-stack-icon: cannot resolve the machine hostname: empty output",
            ),
        ]
        for override, warning in cases:
            with self.subTest(override=override):
                labels, logs = self.run_daemon(
                    self.one_session(self.url("go-app")),
                    ["session:one"],
                    exec_stub={"hostname": override},
                )
                self.assertEqual(labels[-1], {"session:one": NERD_GO + " work"})
                self.assertIn(warning, logs)


if __name__ == "__main__":
    unittest.main()
