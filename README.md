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
