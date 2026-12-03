# rex-stack-icon

[Rex](https://www.superlogical.com/rex) plugin: show a technology icon in each session's label, detected from the repository's files.

It is the Rex counterpart of [herdr-stack-icon](https://github.com/bonkey/herdr-stack-icon).

## Status

The shared label helper is available. The stack icon detector is planned.

## Shared session labels

Pass the stable Rex session ID to `label.lua` from the plugin directory.

```sh
rex do label.lua session=session:YOUR-SESSION-ID slot=stack value=🍏
rex do label.lua session=session:YOUR-SESSION-ID slot=stack value=
rex do label.lua --args '{"session":"session:YOUR-SESSION-ID","slot":"base","value":"007"}'
```

Use `--args` for text that Rex would otherwise parse as a number or boolean. Lua
scripts can use `require("label").update(session_id, slot, value)` when
`label.lua` is on their module path. The function returns `true` or
`nil, error_message`.

The helper stores one JSON record per session in `~/.local/state/rex/labels/`.
It joins the stack icon and PR emoji, then adds a space and the base title.
An empty value clears an icon slot. After a manual rename, the helper keeps
the user's title and continues to accept icon updates.

### Publish a worktree purpose

The worktree opener stores its `purpose` in the same record. Lua callers use
`require("label").publish_purpose(session_id, purpose_json)`, where
`purpose_json` is any JSON value as text, such as `'{"title":"ship"}'`. It
replaces only the `purpose` member, keeps the label slots and other members,
and returns `true` or `nil, error_message`.

### Lock protocol for external writers

Any other writer of `~/.local/state/rex/labels/<session-id>.json`, such as the
opener's `scaffold.sh`, must follow the protocol `label.lua` uses. Otherwise a
concurrent read, modify and write can drop the other writer's fields.

1. Create the lock with `mkdir -m 700 <session-id>.json.lock` in the labels
   directory. `mkdir` fails while another writer holds it; retry briefly, then
   give up and report that the session label is locked.
2. Read the record after taking the lock.
3. Write the full replacement record to `pending.json` inside the lock
   directory. Keep every top-level member you do not own as its original JSON.
4. Rename `pending.json` over `<session-id>.json`. Only do this once the staged
   write succeeded; a failed write must not replace the record.
5. Remove the lock directory with `rmdir` on success, failure, or interruption
   by SIGINT/SIGTERM, after removing any leftover `pending.json`. Install the
   cleanup as an EXIT trap and trap INT/TERM to exit, since POSIX shells skip
   EXIT traps when a signal kills the shell.

```sh
labels="$HOME/.local/state/rex/labels"
lock="$labels/$session.json.lock"
mkdir -p -m 700 "$labels"
mkdir -m 700 "$lock" || exit 1  # retry briefly before giving up; no lock taken yet
set -e  # any failure below aborts before the rename
cleanup() { rm -f "$lock/pending.json"; rmdir "$lock"; }
trap cleanup EXIT
trap 'exit 1' INT TERM  # exiting runs the EXIT cleanup even on a signal
# read "$labels/$session.json", then write the new record to "$lock/pending.json"
mv "$lock/pending.json" "$labels/$session.json"
```

### Recover a stale lock

A writer killed during an update can leave
`~/.local/state/rex/labels/<session-id>.json.lock/` behind. Make sure all label
writers for that session have exited, including writers waiting on the lock.
Remove `pending.json` inside the lock directory if present, then remove the
empty lock directory with `rmdir`. Keep the session's `.json` and
`.json.pending` files. Retry the update so the helper can reconcile any
pending label write against the live session.

### Test

The Rex stub uses Python 3 to decode JSON. Set `LUA_BIN` to a host Lua 5.1
interpreter and `TMPDIR` to a temporary directory inside the worktree.

```sh
LABEL_TEST_HOME=$(mktemp -d "${TMPDIR%/}/rex-label.XXXXXX") &&
  HOME="$LABEL_TEST_HOME" "${LUA_BIN:-lua}" test/test_label.lua
```

## License

MIT
