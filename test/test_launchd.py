#!/usr/bin/env python3
"""The shipped launchd agent: it parses, stays alive and runs daemon.lua for
every session."""

import os
import plistlib
import unittest

import support

PLIST = os.path.join(support.ROOT, "launchd", "dev.bauke.rex-stack-icon.plist")


class LaunchdTest(unittest.TestCase):
    def setUp(self):
        with open(PLIST, "rb") as handle:
            self.agent = plistlib.load(handle)

    def test_the_agent_runs_the_daemon_for_every_session(self):
        rex, command, script, scope = self.agent["ProgramArguments"]
        self.assertEqual((command, scope), ("do", "--all"))
        self.assertTrue(rex.startswith("/"), rex)
        self.assertTrue(script.startswith("/") and script.endswith("/daemon.lua"), script)

    def test_the_agent_is_kept_alive_under_its_label(self):
        self.assertEqual(self.agent["Label"], "dev.bauke.rex-stack-icon")
        self.assertIs(self.agent["KeepAlive"], True)


if __name__ == "__main__":
    unittest.main()
