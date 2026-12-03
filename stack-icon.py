#!/usr/bin/env python3
# Detect the technology stack of a folder's repository and print its icon.
# Ported from herdr-stack-icon (c450aea); daemon.lua runs it for each Rex
# session and writes the result to the session label's `stack` slot.
#
#   python3 stack-icon.py --detect <path> [--icons nerd|emoji]
#
# Prints one line: the icon, or an empty line when nothing matched.
#
# Markers are searched down to depth 3 from the folder, then from the
# repository root. A marker in the folder itself decides alone; markers further
# down decide only when the folder holds none, and package.json then needs a
# lock file next to it. Within the deciding tier the first match wins:
#                                                     nerd             emoji
#   overrides.toml entry                              as configured (see override below)
#   iOS/macOS and Android both present, at any depth  apple + android  🍏🤖
#   *.xcodeproj *.xcworkspace Package.swift Podfile   apple            🍏
#   settings.gradle[.kts] build.gradle[.kts]          android          🤖
#   Cargo.toml                                        rust             🦀
#   go.mod                                            go               🐹
#   package.json                                      nodejs_small     🟩
#   pyproject.toml requirements.txt                   python           🐍
#   nothing matched: an empty line, never a placeholder.
#
# The nerd column is the default. It names a Nerd Fonts glyph, so `apple` is
# nf-dev-apple and `go` is nf-seti-go; NERD below holds the codepoints.
# `--icons emoji` picks the emoji column instead.

import fnmatch
import os
import re
import subprocess
import sys

GIT_TIMEOUT = 10

# Dependency and build folders, next to every dot-directory, are not descended.
PRUNED_DIRS = frozenset(
    ("node_modules", "Pods", "DerivedData", "Carthage", "vendor", "target", "build", "dist")
)

MARKER_NAMES = {
    "Package.swift": "ios",
    "Podfile": "ios",
    "settings.gradle": "android",
    "settings.gradle.kts": "android",
    "build.gradle": "android",
    "build.gradle.kts": "android",
    "Cargo.toml": "rust",
    "go.mod": "go",
    "package.json": "node",
    "pyproject.toml": "py",
    "requirements.txt": "py",
}
MARKER_SUFFIXES = (".xcodeproj", ".xcworkspace")

# The order the deciding tier is searched in.
KINDS = ("ios", "android", "rust", "go", "node", "py")

# Go is the filled Seti gopher at U+E627: nf-dev-go is an outline that thins to a
# smudge at cell size. The others are Devicons in U+E700-U+E7C5. Nerd Fonts v3
# kept both blocks where v2 had them, so the set renders the same in both. A
# terminal without a Nerd Font shows a replacement box for each one.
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

ICON_SETS = {"nerd": NERD, "emoji": EMOJI}
DEFAULT_ICON_SET = "nerd"

LOCK_FILES = (
    "package-lock.json",
    "npm-shrinkwrap.json",
    "yarn.lock",
    "pnpm-lock.yaml",
    "bun.lockb",
    "bun.lock",
)

# One `key = "icon"` per line, with an optional trailing comment.
OVERRIDE_LINE = re.compile(
    r'^[ \t\r\f\v]*("[^"]+"|[A-Za-z0-9_.~/*?-]+)[ \t\r\f\v]*=[ \t\r\f\v]*"[^"]*"[ \t\r\f\v]*(#.*)?$'
)

BLANK = " \t\r\f\v"


def log(message):
    print("stack-icon: %s" % message, file=sys.stderr, flush=True)


def env(name, default=""):
    """Like ${NAME:-default}: an empty value falls back too."""
    return os.environ.get(name) or default


def config_dir():
    """The plugin's config folder, which holds overrides.toml."""
    return os.path.join(env("HOME"), ".config", "rex", "rex-stack-icon")


def basename(path):
    """basename(1): a trailing slash is not a component."""
    stripped = path.rstrip("/")
    if not stripped:
        return "/" if path else ""
    return stripped.rsplit("/", 1)[-1]


# --------------------------------------------------------------------------
# Git
# --------------------------------------------------------------------------


def git_output(cwd, args):
    """stdout of a git command in `cwd`, empty when it cannot run."""
    if not cwd or not os.path.isdir(cwd):
        return ""
    try:
        done = subprocess.run(
            ["git", "-C", cwd] + args,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=GIT_TIMEOUT,
        )
    except (OSError, subprocess.SubprocessError):
        return ""
    return done.stdout.decode("utf-8", "replace").rstrip("\n")


def repo_name(path):
    """Name of the repository a checkout belongs to: the main checkout's directory,
    also for linked worktrees (so "ripgrep" for ripgrep.feature-x)."""
    common = git_output(path, ["rev-parse", "--path-format=absolute", "--git-common-dir"])
    if not common:
        return basename(path)
    if common.endswith("/.git"):
        return basename(os.path.dirname(common))
    return basename(common)


# --------------------------------------------------------------------------
# Detection
# --------------------------------------------------------------------------


def marker_kind(name):
    """The stack a marker file name stands for, or None."""
    if name.endswith(MARKER_SUFFIXES):
        return "ios"
    return MARKER_NAMES.get(name)


def markers(root):
    """(path, depth) for every marker under `root`, down to depth 3. Dot-directories
    (.git, .opencode, .build, .venv, ...) and dependency or build folders are skipped."""
    found = []
    for dirpath, dirnames, filenames in os.walk(root, topdown=True):
        relative = os.path.relpath(dirpath, root)
        depth = 0 if relative == os.curdir else relative.count(os.sep) + 1
        dirnames[:] = [d for d in dirnames if d[:1] != "." and d not in PRUNED_DIRS]
        for name in filenames + dirnames:
            if marker_kind(name) is not None:
                found.append((os.path.join(dirpath, name), depth + 1))
        if depth >= 2:
            # Anything below would sit at depth 4.
            dirnames[:] = []
    return found


def has_lockfile(directory):
    """A JavaScript lock file next to a package.json."""
    return any(os.path.isfile(os.path.join(directory, name)) for name in LOCK_FILES)


def detect(root, icon_set):
    """Markers are searched down to depth 3, skipping dependency and build folders.
    A marker in the folder itself decides alone, so a repository with its own
    pyproject.toml is Python even when a sub-app one level down has package.json;
    markers further down decide only when the folder itself holds none (a monorepo
    with ios/App/Foo.xcodeproj and backend/). iOS and Android markers together are
    the KMP case at any depth, and show both icons. Further down, package.json
    counts only next to a lock file: a repository that uses npm for tooling keeps
    its own stack."""
    every = set()
    top = set()
    for path, depth in markers(root):
        kind = marker_kind(basename(path))
        if kind is None:
            continue
        if kind == "node" and depth > 1 and not has_lockfile(os.path.dirname(path)):
            continue
        every.add(kind)
        if depth == 1:
            top.add(kind)
    if "ios" in every and "android" in every:
        return icon_set["ios"] + icon_set["android"]
    deciding = top or every
    for kind in KINDS:
        if kind in deciding:
            return icon_set[kind]
    return ""


def icons(name):
    """The icons of the named set, keyed by stack. No name gives the default; an
    unknown name keeps the default and is logged."""
    if not name:
        return ICON_SETS[DEFAULT_ICON_SET]
    if name not in ICON_SETS:
        log(
            'icons = "%s" is not one of %s; using "%s"'
            % (name, ", ".join(sorted(ICON_SETS)), DEFAULT_ICON_SET)
        )
        return ICON_SETS[DEFAULT_ICON_SET]
    return ICON_SETS[name]


def override(root):
    """overrides.toml in the plugin config folder: one `key = "icon"` per line,
    key = repository name, checkout directory name, or a path glob (`~/`
    allowed). The icon is any string, so it wins over both icon sets. An empty
    icon hides the icon. A file with an unparsable line is ignored whole.
    Returns the icon on a match, None otherwise."""
    path = os.path.join(config_dir(), "overrides.toml")
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError as error:
        log("ignoring %s: cannot read: %s" % (path, error))
        return None
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()

    entries = []
    for line in lines:
        if line == "" or line.startswith("#"):
            continue
        if not OVERRIDE_LINE.match(line):
            log("ignoring %s: cannot parse line: %s" % (path, line))
            return None
        key = line.split("=", 1)[0].strip(BLANK)
        if key.startswith('"'):
            key = key[1:]
        if key.endswith('"'):
            key = key[:-1]
        value = line.split("=", 1)[1].split('"', 1)[1].split('"', 1)[0]
        if key.startswith("~/"):
            key = os.path.join(env("HOME"), key[2:])
        entries.append((key, value))

    name = repo_name(root)
    checkout = basename(root)
    for key, value in entries:
        for candidate in (name, checkout, root):
            if fnmatch.fnmatchcase(candidate, key):
                return value
    return None


def icon_for(cwd, icon_set_name):
    """The folder itself is checked before the repository root, so a session
    opened in a package inside a larger repo shows that package's stack. A
    folder outside a git checkout gets no icon: a home directory that holds a
    project three folders down is not that project. An overrides.toml entry
    still decides, there as everywhere."""
    root = git_output(cwd, ["rev-parse", "--show-toplevel"])
    configured = override(root or cwd)
    if configured is not None:
        return configured
    if not root:
        return ""
    chosen = icons(icon_set_name)
    icon = ""
    if cwd != root:
        icon = detect(cwd, chosen)
    if not icon:
        icon = detect(root, chosen)
    return icon


# --------------------------------------------------------------------------
# Command line
# --------------------------------------------------------------------------


def usage():
    print(
        "stack-icon.py: usage: stack-icon.py --detect <path> [--icons nerd|emoji]",
        file=sys.stderr,
    )
    return 1


def main(argv):
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError):
            pass

    options = {}
    rest = list(argv)
    while rest:
        option = rest.pop(0)
        if option not in ("--detect", "--icons") or not rest or option in options:
            return usage()
        options[option] = rest.pop(0)
    if not options.get("--detect"):
        return usage()

    print(icon_for(options["--detect"], options.get("--icons", "")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
