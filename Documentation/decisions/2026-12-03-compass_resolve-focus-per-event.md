---
title: Resolve the focused terminal on every event
id: 2026-12-03-compass
date: 2026-12-03
areas: [daemon, rex-api]
references: []
tldr: daemon.lua asks Rex for a session's focused block with target.resolve each time it needs it instead of tracking focus itself.
---

## Context
The stack icon follows the session's focused terminal: startup and session
creation read that terminal's pwd, and a `terminal.pwd_changed` report counts
only when it comes from that terminal. Rex documents the events but not the
result shapes of `session.list`, `target.resolve` or the terminal's `pwd`
method.

## Decision
`daemon.lua` keeps no focus state. `focused_block(session_id)` calls
`target.resolve` with `kinds = {"block"}`, an empty query and
`scope = {session = session_id}` whenever it needs the focused block, and
compares it with `ctx.block_id` for folder reports. The assumed result shapes
(`results[1].target.id`, `sessions[i].session_id`, `pwd`) live in one function
each and are mirrored by the stub in `test/daemon_harness.lua`.

## Alternatives Considered
Reading the focused block from `session.view`, which the ticket allows as an
equivalent; its layout payload is undocumented too and larger to walk.
Tracking focus from `active_window_changed` and `session_view_changed` events
was rejected because focus-only updates are out of scope and the cache could
drift from the server.

## Consequences
- One extra server call per folder report; reports arrive at human pace.
- If a live server returns different shapes, only `focused_block`,
  `show_session` and the startup loop change, plus the stub.
- Live confirmation of the payloads remains a follow-up once Rex is available.
