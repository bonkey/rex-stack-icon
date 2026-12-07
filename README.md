# rex-stack-icon

[Rex](https://www.superlogical.com/rex) plugin: show a technology icon in each session's label, detected from the repository's files.

It is the Rex counterpart of [herdr-stack-icon](https://github.com/bonkey/herdr-stack-icon).

## Install

1. Clone the plugin into its config folder:

   ```sh
   git clone https://github.com/bonkey/rex-stack-icon.git ~/.config/rex/rex-stack-icon
   ```

2. Set it up. Optionally copy `config.example.lua` to
   `~/.config/rex/rex-stack-icon/config.lua` and `overrides.example.toml` to
   `~/.config/rex/rex-stack-icon/overrides.toml` and edit them (see
   [Configuration](#configuration)). The config file is optional: without it the
   plugin runs with the defaults. To have Rex check the options whenever it
   loads its own config, add this to `~/.config/rex/init.lua` and reload it:

   ```lua
   local path = os.getenv("HOME") .. "/.config/rex/rex-stack-icon/config.lua"
   local file = io.open(path, "r")
   local options = nil
   if file then
     file:close()
     options = dofile(path)
   end
   require("rex-stack-icon.init").setup(options)
   ```

   ```sh
   rex config reload
   ```

3. Run the daemon for every session with launchd. Copy
   `launchd/dev.bauke.rex-stack-icon.plist` to `~/Library/LaunchAgents/`.
   launchd does not expand `~` or `$HOME`, so replace the two paths in
   `ProgramArguments` with absolute ones: the Rex binary (`command -v rex`)
   and `daemon.lua` in your clone, such as
   `/Users/you/.config/rex/rex-stack-icon/daemon.lua`. Then load it:

   ```sh
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.bauke.rex-stack-icon.plist
   ```

   `KeepAlive` restarts the daemon when it exits. To run it by hand instead:

   ```sh
   rex do ~/.config/rex/rex-stack-icon/daemon.lua --all
   ```

The daemon runs the detector with `python3` and `git` from its `PATH`.

## Behavior

`daemon.lua` listens to every session (`rex do --all`). Each session's label
starts with the icon of the folder its focused terminal is in:

- At startup, and when a session is created, it asks the focused terminal of
  the session's active window for its folder. A terminal that has not
  reported a folder yet is picked up by its next report.
- When a terminal reports a new folder (`terminal.pwd_changed`), the icon
  follows if that terminal is the session's focused one. A background
  terminal does not replace the session's icon.
- A folder with no match clears the icon. A report that is missing,
  malformed, from another host or not a folder is ignored. If the detector
  fails to run, the label keeps its icon.

The icon goes to the shared `stack` slot of the session label (see
[Shared session labels](#shared-session-labels)), so it sits next to the
other plugins' icons and survives a manual rename.

### Detection

`stack-icon.py --detect <path> [--icons nerd|emoji]` prints the icon for a
folder, or an empty line when nothing matches.

Markers are searched down to depth 3, skipping dot folders and `node_modules`,
`Pods`, `DerivedData`, `Carthage`, `vendor`, `target`, `build` and `dist`.
The folder itself is checked before the repository root. A marker in the
folder itself decides alone; markers further down decide only when the folder
holds none, and a `package.json` further down needs a lock file next to it. A
folder outside a git checkout gets no icon, unless an override matches.

| Rule, first match wins | Nerd Font (default) | Emoji |
| --- | --- | --- |
| entry in `overrides.toml` | as configured | as configured |
| iOS/macOS **and** Android markers, at any depth (KMP) | `U+E711` + `U+E70E` | 🍏🤖 |
| `*.xcodeproj`, `*.xcworkspace`, `Package.swift`, `Podfile` | `U+E711` nf-dev-apple | 🍏 |
| `settings.gradle[.kts]`, `build.gradle[.kts]` | `U+E70E` nf-dev-android | 🤖 |
| `Cargo.toml` | `U+E7A8` nf-dev-rust | 🦀 |
| `go.mod` | `U+E627` nf-seti-go | 🐹 |
| `package.json` | `U+E718` nf-dev-nodejs_small | 🟩 |
| `pyproject.toml`, `requirements.txt` | `U+E73C` nf-dev-python | 🐍 |

## Configuration

`~/.config/rex/rex-stack-icon/config.lua` returns a table of options for the
daemon. `init.lua`'s `setup(opts)` checks it.

| Option | Values | Default |
| --- | --- | --- |
| `icons` | `"nerd"` for Nerd Font glyphs, `"emoji"` for emoji. An unknown name keeps the default and is logged. | `"nerd"` |

```lua
return { icons = "emoji" }
```

Restart the daemon after changing it:
`launchctl kickstart -k gui/$(id -u)/dev.bauke.rex-stack-icon`.

### Overrides

`~/.config/rex/rex-stack-icon/overrides.toml` holds one `key = "icon"` per
line. The key is a repository name (a linked worktree matches its main
checkout's name), a checkout folder name or a path glob (`~/` allowed). The
first matching entry wins, also outside a git checkout. The icon is any text;
an empty icon clears it. A file with a line that does not parse is ignored
whole. See `overrides.example.toml`. The detector reads the file on every
run, so changes apply at the next folder change.

## Shared session labels

Pass the stable Rex session ID to `label.lua` from the plugin directory.

```sh
rex do label.lua session=session:YOUR-SESSION-ID slot=stack value=🍏
rex do label.lua session=session:YOUR-SESSION-ID slot=stack value=
rex do label.lua --args '{"session":"session:YOUR-SESSION-ID","slot":"base","value":"007"}'
```

Use `--args` for text that Rex would otherwise parse as a number or boolean. Lua
scripts can use `require("label").update(session_id, slot, value)` when
`label.lua` is on their module path. The function returns
`{ label = <the label Rex shows>, changed = <whether Rex was asked> }`, or
`nil, error_message`.

`label.lua` is the shared Rex session-label helper, copied byte-for-byte from
[rex-pr-emoji](https://github.com/bonkey/rex-pr-emoji). Change it there first,
then copy it here unchanged.

The helper stores one JSON record per session in `~/.local/state/rex/labels/`.
It joins the stack icon and PR emoji, then adds a space and the base title.
An empty value clears an icon slot. When the live label no longer reads what
the record last `written`, the session was renamed by hand: the helper strips
the old icons from its front, keeps the rest as the user's title, and continues
to accept icon updates. It keeps `purpose` and every other member it does not
own as found.

### Lock protocol for external writers

Any other writer of `~/.local/state/rex/labels/<session-id>.json`, such as the
worktree opener's `scaffold.sh`, must follow the protocol `label.lua` uses.
Otherwise a concurrent read, modify and write can drop the other writer's
fields. An external writer changes `purpose` like any other field, under the
same lock.

1. Create the lock with `mkdir <session-id>.json.lock` (no `-p`) in the labels
   directory. `mkdir` fails while another writer holds it; retry for about two
   seconds, then give up and report that the session label is locked.
2. Write `<epoch seconds> <token>` to `owner` inside the lock directory, where
   the token is unique to this writer.
3. Read the record after taking the lock.
4. Write the full replacement record to a file named uniquely for this writer
   beside the record, such as `<session-id>.json.<token>.tmp`. Keep every
   member you do not own.
5. Rename the staged file over `<session-id>.json`. Only do this once the
   staged write succeeded; a failed write must not replace the record.
6. Release the lock on success, failure, or interruption by SIGINT/SIGTERM:
   remove `owner`, then the lock directory with `rmdir`. Install the cleanup as
   an EXIT trap and trap INT/TERM to exit, since POSIX shells skip EXIT traps
   when a signal kills the shell.

```sh
labels="$HOME/.local/state/rex/labels"
lock="$labels/$session.json.lock"
token="scaffold-$$-$(date +%s)"
staged="$labels/$session.json.$token.tmp"
mkdir -p "$labels"
mkdir "$lock" || exit 1  # retry for about two seconds before giving up; no lock taken yet
printf '%s %s' "$(date +%s)" "$token" > "$lock/owner"
set -e  # any failure below aborts before the rename
cleanup() { rm -f "$staged"; rm -f "$lock/owner"; rmdir "$lock"; }
trap cleanup EXIT
trap 'exit 1' INT TERM  # exiting runs the EXIT cleanup even on a signal
# read "$labels/$session.json", set "purpose", then write the new record to "$staged"
mv "$staged" "$labels/$session.json"
```

### Recover a stale lock

A writer killed during an update can leave
`~/.local/state/rex/labels/<session-id>.json.lock/` behind. The helper breaks
it by itself when its `owner` file is more than 30 seconds old, or when the
lock still has no `owner` once a two-second wait is over. To clear one by
hand, make sure all label writers for that session have exited, then remove
`owner` inside the lock directory and the empty lock directory with `rmdir`.
Keep the session's `.json` file.

## Development

The tests need Python 3, git and a Lua 5.1 interpreter (such as LuaJIT) in
`LUA_BIN`. Keep temporary files inside the worktree with `TMPDIR`.

```sh
export TMPDIR="$PWD/tmp" LUA_BIN=luajit
mkdir -p "$TMPDIR"
python3 -m unittest discover -s test -v
plutil -lint launchd/dev.bauke.rex-stack-icon.plist
```

`test/test_detect.py` runs the detector on git fixtures with both icon sets
and with overrides. `test/test_daemon.py` runs `daemon.lua` in a stub Rex
runtime (`test/daemon_harness.lua`), feeding it events shaped as the
[Rex events reference](https://www.superlogical.com/rex/docs/reference/events)
documents them, and reads the labels the shared helper writes. Each case uses
its own `HOME`.

The stub answers `session.list`, `target.resolve` and the terminal's `pwd`
method with the payloads `daemon.lua` expects: `{sessions = {{session_id}}}`,
`{results = {{status, target = {id}}}}` and `{pwd = "file://..."}`. Rex does
not document these result shapes; confirm them against a live server with
`rex api describe target.resolve` and friends.

The label helper has its own Lua test:

```sh
LABEL_TEST_HOME=$(mktemp -d "${TMPDIR%/}/rex-label.XXXXXX") &&
  HOME="$LABEL_TEST_HOME" "${LUA_BIN:-lua}" test/test_label.lua
```

## License

MIT
