#!/usr/bin/env python3
"""Fixture tests for the detection rules, the two icon sets and overrides. Each
case builds a folder tree, runs `stack-icon.py --detect` on it and compares the
icon. No Rex and no network: HOME points at a folder the case owns, which also
holds the plugin config folder with overrides.toml. A fixture is a git
checkout, because a folder outside one is detected as nothing.

    python3 -m unittest discover -s test
"""

import os
import unittest

import support

# The marker that stands for each stack, and the icon each set reports for it.
# Every stack appears in both tables, so a glyph that is empty or missing fails
# a case instead of quietly leaving the label blank.
MARKERS = {
    "ios": "Package.swift",
    "android": "settings.gradle.kts",
    "rust": "Cargo.toml",
    "go": "go.mod",
    "node": "package.json",
    "py": "pyproject.toml",
}

NERD = {
    "ios": "",  # nf-dev-apple
    "android": "",  # nf-dev-android
    "rust": "",  # nf-dev-rust
    "go": "",  # nf-seti-go
    "node": "",  # nf-dev-nodejs_small
    "py": "",  # nf-dev-python
}

EMOJI = {
    "ios": "🍏",
    "android": "🤖",
    "rust": "🦀",
    "go": "🐹",
    "node": "🟩",
    "py": "🐍",
}


class Fixtures(unittest.TestCase):
    # The --icons value passed to the detector, or None for the default.
    icons = None

    def setUp(self):
        self.work = support.workdir(self, "stack-icon-test.")
        self.home = os.path.join(self.work, "home")
        os.makedirs(self.home)
        self.cases = 0

    def icon_of(self, folder):
        args = ["--detect", folder]
        if self.icons is not None:
            args += ["--icons", self.icons]
        code, out, _ = support.run_logged(args, support.environment(self.home))
        self.assertEqual(code, 0)
        return out.rstrip("\n")

    def fixture(self, *entries):
        """Create each entry under a fresh checkout and return its icon. An
        entry ending in / is created as a directory."""
        self.cases += 1
        folder = os.path.join(self.work, "case%d" % self.cases)
        support.make_repo(folder)
        for entry in entries:
            if entry.endswith("/"):
                os.makedirs(os.path.join(folder, entry), exist_ok=True)
            else:
                support.write(os.path.join(folder, entry))
        return self.icon_of(folder)


class DetectTest(Fixtures):
    """The rules that pick a stack. The icon set is pinned to emoji, so a rule
    is read against one fixed alphabet."""

    icons = "emoji"

    # The folder's own marker decides.

    def test_own_pyproject_beats_a_sub_app_package_json(self):
        icon = self.fixture("pyproject.toml", "viewer/package.json", "viewer/package-lock.json")
        self.assertEqual(icon, "🐍")

    def test_own_package_json_beats_a_crate_further_down(self):
        icon = self.fixture("package.json", "package-lock.json", "utilities/parser/Cargo.toml")
        self.assertEqual(icon, "🟩")

    def test_own_go_mod(self):
        self.assertEqual(self.fixture("go.mod"), "🐹")

    def test_ios_and_android_in_the_folder_itself(self):
        self.assertEqual(self.fixture("Package.swift", "settings.gradle.kts"), "🍏🤖")

    # Markers further down decide when the folder itself holds none.

    def test_monorepo_ios_beats_a_backend_package_json(self):
        icon = self.fixture("ios/App/App.xcodeproj/", "backend/package.json", "backend/yarn.lock")
        self.assertEqual(icon, "🍏")

    def test_kmp_ios_and_android_at_different_depths(self):
        icon = self.fixture("settings.gradle.kts", "iosApp/iosApp.xcodeproj/")
        self.assertEqual(icon, "🍏🤖")

    # package.json only counts in the folder itself or next to a lock file.

    def test_npm_for_tooling_only_no_lock_file(self):
        self.assertEqual(self.fixture("docs/tools/package.json"), "")

    def test_sub_app_with_a_lock_file(self):
        icon = self.fixture("docs/tools/package.json", "docs/tools/yarn.lock")
        self.assertEqual(icon, "🟩")

    def test_no_marker_at_all(self):
        self.assertEqual(self.fixture("README.md"), "")

    # Depth and skip lists.

    def test_a_marker_at_depth_four_is_not_seen(self):
        self.assertEqual(self.fixture("a/b/c/go.mod"), "")

    def test_a_marker_at_depth_three_is_seen(self):
        self.assertEqual(self.fixture("a/b/go.mod"), "🐹")

    def test_dependency_and_dot_folders_are_skipped(self):
        icon = self.fixture("node_modules/x/Cargo.toml", ".build/go.mod", "pyproject.toml")
        self.assertEqual(icon, "🐍")

    # The current folder is checked before the repository root.

    def test_a_package_folder_beats_the_repository_root(self):
        self.fixture("go.mod", "tools/viewer/Cargo.toml")
        self.assertEqual(self.icon_of(os.path.join(self.work, "case1", "tools", "viewer")), "🦀")

    def test_a_folder_without_markers_falls_back_to_the_root(self):
        self.fixture("go.mod", "docs/README.md")
        self.assertEqual(self.icon_of(os.path.join(self.work, "case1", "docs")), "🐹")

    # A path that the shell version's `cut -d'"'` string picking could not carry.

    def test_a_path_containing_a_double_quote(self):
        folder = support.make_repo(os.path.join(self.work, 'say "hi"'))
        support.write(os.path.join(folder, "go.mod"))
        self.assertEqual(self.icon_of(folder), "🐹")


class IconSetTest(Fixtures):
    """Which alphabet a decided stack is reported in. A case sees the shipped
    default until it asks for a set."""

    def each_stack(self, wanted):
        for kind in sorted(MARKERS):
            with self.subTest(kind=kind):
                self.assertTrue(wanted[kind], "the table has no icon for %s" % kind)
                self.assertEqual(self.fixture(MARKERS[kind]), wanted[kind])

    def test_nerd_font_glyphs_are_the_default(self):
        self.each_stack(NERD)

    def test_nerd_can_be_asked_for_by_name(self):
        self.icons = "nerd"
        self.each_stack(NERD)

    def test_the_option_switches_to_emoji(self):
        self.icons = "emoji"
        self.each_stack(EMOJI)

    def test_an_unknown_set_keeps_the_default(self):
        self.icons = "runes"
        self.each_stack(NERD)

    def test_an_unknown_set_is_logged(self):
        folder = support.make_repo(os.path.join(self.work, "logged"))
        support.write(os.path.join(folder, "go.mod"))
        args = ["--detect", folder, "--icons", "runes"]
        code, out, log = support.run_logged(args, support.environment(self.home))
        self.assertEqual((code, out), (0, NERD["go"] + "\n"))
        self.assertIn('icons = "runes" is not one of emoji, nerd; using "nerd"', log)

    def test_kmp_shows_both_technologies_in_both_sets(self):
        both = ("Package.swift", "settings.gradle.kts")
        self.assertEqual(self.fixture(*both), NERD["ios"] + NERD["android"])
        self.icons = "emoji"
        self.assertEqual(self.fixture(*both), EMOJI["ios"] + EMOJI["android"])

    def test_an_override_beats_both_sets(self):
        """An overrides.toml icon is any string, so it wins over whichever set
        is in force. The key globs over the folder name every fixture gets."""
        support.write_overrides(self.home, '"case*" = "🏒"\n')
        self.assertEqual(self.fixture("go.mod"), "🏒")
        self.icons = "emoji"
        self.assertEqual(self.fixture("go.mod"), "🏒")


class OverrideTest(Fixtures):
    """overrides.toml keys: repository name, checkout name or path glob."""

    icons = "emoji"

    def test_the_first_matching_entry_wins(self):
        support.write_overrides(self.home, '"case1" = "🥇"\n"case*" = "🥈"\n')
        self.assertEqual(self.fixture("go.mod"), "🥇")

    def test_an_empty_override_hides_the_icon(self):
        support.write_overrides(self.home, '# hide it\n"case*" = ""\n')
        self.assertEqual(self.fixture("go.mod"), "")

    def test_a_home_relative_path_glob(self):
        support.write_overrides(self.home, '"~/projects/*" = "💼"\n')
        folder = support.make_repo(os.path.join(self.home, "projects", "app"))
        support.write(os.path.join(folder, "go.mod"))
        self.assertEqual(self.icon_of(folder), "💼")

    def test_a_linked_worktree_matches_by_repository_name(self):
        support.write_overrides(self.home, '"ripgrep" = "🔎"\n')
        repo = support.make_repo(os.path.join(self.work, "ripgrep"))
        worktree = support.make_worktree(repo, os.path.join(self.work, "ripgrep.feature-x"))
        support.write(os.path.join(worktree, "Cargo.toml"))
        self.assertEqual(self.icon_of(worktree), "🔎")

    def test_a_linked_worktree_matches_by_its_own_folder_name(self):
        support.write_overrides(self.home, '"*.feature-x" = "🧪"\n')
        repo = support.make_repo(os.path.join(self.work, "ripgrep"))
        worktree = support.make_worktree(repo, os.path.join(self.work, "ripgrep.feature-x"))
        support.write(os.path.join(worktree, "Cargo.toml"))
        self.assertEqual(self.icon_of(worktree), "🧪")

    def test_a_file_with_an_unparsable_line_is_ignored_whole(self):
        support.write_overrides(self.home, '"case*" = "🏒"\nthis is not toml\n')
        self.assertEqual(self.fixture("go.mod"), "🐹")

    def test_an_unreadable_file_is_ignored_whole(self):
        if os.geteuid() == 0:
            self.skipTest("root can read a 000 file")
        support.write_overrides(self.home, '"case*" = "🏒"\n')
        path = os.path.join(support.config_dir(self.home), "overrides.toml")
        os.chmod(path, 0o000)
        self.addCleanup(os.chmod, path, 0o644)
        folder = support.make_repo(os.path.join(self.work, "case-unreadable"))
        support.write(os.path.join(folder, "go.mod"))
        returncode, out, err = support.run_logged(
            ["--detect", folder, "--icons", "emoji"],
            support.environment(self.home),
        )
        self.assertEqual(returncode, 0)
        self.assertEqual(out, "🐹\n")
        self.assertIn("cannot read", err)
        self.assertIn(path, err)


class OutsideACheckoutTest(Fixtures):
    """A folder that is not a git checkout is not a project. A home directory
    holds somebody's demo three folders down; that must not become its icon."""

    icons = "emoji"

    def plain(self, *entries):
        """Like `fixture`, without making the folder a checkout."""
        self.cases += 1
        folder = os.path.join(self.work, "plain%d" % self.cases)
        os.makedirs(folder)
        for entry in entries:
            support.write(os.path.join(folder, entry))
        return folder

    def test_a_project_further_down_gives_no_icon(self):
        folder = self.plain("Documents/demo/package.json", "Documents/demo/package-lock.json")
        self.assertEqual(self.icon_of(folder), "")

    def test_even_a_marker_in_the_folder_itself_gives_no_icon(self):
        self.assertEqual(self.icon_of(self.plain("go.mod")), "")

    def test_an_override_still_decides(self):
        support.write_overrides(self.home, '"plain*" = "🏒"\n')
        self.assertEqual(self.icon_of(self.plain("go.mod")), "🏒")

    def test_an_empty_override_still_decides(self):
        support.write_overrides(self.home, '"plain*" = ""\n')
        self.assertEqual(self.icon_of(self.plain("go.mod")), "")

    def test_a_checkout_of_the_same_tree_is_detected(self):
        """The same folders inside a checkout keep their icon, so the rule above
        turns on being a repository and on nothing else."""
        folder = self.plain("Documents/demo/package.json", "Documents/demo/package-lock.json")
        support.make_repo(folder)
        self.assertEqual(self.icon_of(folder), EMOJI["node"])


class CommandLineTest(Fixtures):
    """The option forms daemon.lua and people use."""

    def test_icons_may_come_before_detect(self):
        folder = support.make_repo(os.path.join(self.work, "order"))
        support.write(os.path.join(folder, "go.mod"))
        args = ["--icons", "emoji", "--detect", folder]
        code, out, _ = support.run_logged(args, support.environment(self.home))
        self.assertEqual((code, out), (0, "🐹\n"))

    def test_no_match_prints_an_empty_line(self):
        folder = support.make_repo(os.path.join(self.work, "empty"))
        code, out, _ = support.run_logged(["--detect", folder], support.environment(self.home))
        self.assertEqual((code, out), (0, "\n"))

    def test_a_missing_path_is_a_usage_error(self):
        code, out, log = support.run_logged(["--detect"], support.environment(self.home))
        self.assertEqual((code, out), (1, ""))
        self.assertIn("usage: stack-icon.py --detect <path>", log)


if __name__ == "__main__":
    unittest.main()
