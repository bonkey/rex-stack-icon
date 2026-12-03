---
title: Guard the README setup snippet with an io.open existence check
id: 2026-12-03-latch
date: 2026-12-03
areas: [readme, install, config]
references: []
tldr: The README install snippet checks that the optional config.lua exists with io.open before dofile-ing it, matching daemon.lua's read_config, so Rex's config load works for users who keep the defaults.
---

## Context
The Install step presents `~/.config/rex/rex-stack-icon/config.lua` as
optional, but the snippet for `~/.config/rex/init.lua` called `dofile` on it
unconditionally (MPP-35). `dofile` raises "cannot open ... No such file or
directory" when the file is absent, so Rex failed the whole config load for
every user who kept the defaults, dropping everything after the snippet.
`daemon.lua`'s `read_config` already tolerates the missing file; the
documented snippet contradicted that design.

## Decision
The README snippet (`README.md`, Install step 2) now opens the path with
`io.open`, closes the handle, and `dofile`s it only when it exists; otherwise
it calls `require("rex-stack-icon.init").setup(nil)`. The Install prose states
that `config.lua` is optional and the defaults apply without it.
`test/test_readme.py` extracts that fenced `lua` block from the README, strips
its three-space list indentation, and runs it under `LUA_BIN` with a stub
`rex-stack-icon/init` module in an isolated HOME, asserting what `setup`
receives both with and without `config.lua`.

## Alternatives Considered
- `pcall(dofile, path) or {}` — rejected: `pcall` returns `true` on success,
  so `setup` would receive a boolean instead of the options table, and it also
  swallows real syntax and runtime errors in a user's `config.lua` that
  `daemon.lua` surfaces.
- Moving the guard into a helper Lua file the README references — rejected:
  the snippet stays inline in the Install step, where users copy it from, and
  keeps `init.lua`/`daemon.lua` untouched.
- No automated test, only a manual verification note — rejected: the check
  runs headless and the README/test pair must stay in sync.

## Consequences
- Following the documented steps works with or without the optional file.
- A broken `config.lua` still fails loudly, as in `daemon.lua`.
- The test reads the shipped README text, so editing the snippet without
  keeping it runnable fails the suite.
