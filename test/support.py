"""Shared fixtures: the detector entry point, git checkouts, an isolated HOME
and the plugin config folder inside it."""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "stack-icon.py")


def make_repo(folder):
    """Make `folder` a git checkout, which every session folder worth an icon
    is. A folder outside a checkout is detected as nothing, so a fixture that
    tests the rules has to be one."""
    os.makedirs(folder, exist_ok=True)
    git(folder, "init", "-q")
    return folder


def git(folder, *args):
    """Run git in `folder` with a fixed identity, so commits work under any HOME."""
    subprocess.run(
        ["git", "-C", folder, "-c", "user.name=test", "-c", "user.email=test@example.com"]
        + list(args),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
    )


def make_worktree(repo, folder):
    """Add a linked worktree of `repo` at `folder`."""
    git(repo, "commit", "-q", "--allow-empty", "-m", "fixture")
    git(repo, "worktree", "add", "-q", "--detach", folder)
    return folder


def write(path, text=""):
    """Create a file, and the folders leading to it."""
    folder = os.path.dirname(path)
    if folder:
        os.makedirs(folder, exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)
    return path


def config_dir(home):
    """The plugin config folder under an isolated HOME."""
    return os.path.join(home, ".config", "rex", "rex-stack-icon")


def write_overrides(home, text):
    """Write overrides.toml into the plugin config folder under `home`."""
    return write(os.path.join(config_dir(home), "overrides.toml"), text)


def environment(home, **extra):
    """The current environment with HOME pointing at `home`. Git stops looking
    for a checkout at the folder that holds `home`, so a fixture under a
    worktree-local TMPDIR is not read as part of this repository."""
    ceiling = os.path.dirname(home)
    return dict(os.environ, HOME=home, GIT_CEILING_DIRECTORIES=ceiling, **extra)


def run_logged(args, env, timeout=60):
    """Run the detector and return (returncode, stdout, stderr)."""
    done = subprocess.run(
        [sys.executable, SCRIPT] + args,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
        timeout=timeout,
    )
    return done.returncode, done.stdout.decode("utf-8"), done.stderr.decode("utf-8")


def workdir(case, prefix):
    """A temporary folder removed when the test ends. tempfile honours TMPDIR."""
    directory = os.path.realpath(tempfile.mkdtemp(prefix=prefix))
    case.addCleanup(shutil.rmtree, directory, True)
    return directory
