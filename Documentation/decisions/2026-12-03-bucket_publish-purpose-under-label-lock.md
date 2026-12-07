---
title: Publish worktree purpose under the session label lock
id: 2026-12-03-bucket
date: 2026-12-03
areas: [rex, labels]
references: [2026-12-03-turnstile, 2026-12-03-envelope, 2026-12-07-trellis]
tldr: The worktree purpose is written through the same per-session directory lock as label updates, so neither writer drops the other's fields.
---

## Context

The worktree opener published `purpose` by reading and replacing the session record without the lock that [2026-12-03-turnstile](2026-12-03-turnstile_serialize-label-updates.md) introduced. A label update could then discard a fresh purpose, or the opener could discard fresh icon state.

## Decision

`label.lua` gains `label.publish_purpose(session_id, purpose_json)`. It shares one `with_lock` helper with `label.update`: take `<session>.json.lock` with `mkdir`, stage `pending.json` inside it, rename it over the record, then remove the lock. Publication keeps every other member as its original JSON, as in [2026-12-03-envelope](2026-12-03-envelope_preserve-foreign-json-members.md), and replaces only `purpose`. The README documents the same protocol for writers outside Lua, such as `scaffold.sh`.

## Alternatives Considered

No other approaches were evaluated. The ticket ruled out a second locking protocol.

## Consequences

- Purpose publication and label updates for one session are serialized; neither loses the other's fields.
- A busy lock makes publication fail with "session label is locked" instead of waiting indefinitely.
- `scaffold.sh` must still be changed in its own repository to call `publish_purpose` or follow the documented protocol.
