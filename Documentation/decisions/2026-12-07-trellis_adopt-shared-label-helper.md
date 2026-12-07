---
title: Adopt the shared label.lua from rex-pr-emoji
id: 2026-12-07-trellis
date: 2026-12-07
areas: [rex, labels]
references: [2026-12-03-turnstile, 2026-12-03-envelope, 2026-12-03-bucket, 2026-12-03-acorn]
tldr: label.lua is now a byte-for-byte copy of rex-pr-emoji's shared helper, so every Rex plugin locks and reads the session label record the same way.
---

## Context
rex-stack-icon, rex-pr-emoji and rex-fm-title all write `~/.local/state/rex/labels/<session id>.json`. This repository's own `label.lua` used a `mkdir -m 700` lock with a staged `pending.json`, a `<session id>.json.pending` journal with Rex revisions, and a `publish_purpose` entry point. The other plugins compare the live label against `written` instead, so a write by one plugin could be taken for a manual rename by another. rex-fm-title already adopted rex-pr-emoji's helper as the canonical copy.

## Decision
The root `label.lua` is copied byte-for-byte from bonkey/rex-pr-emoji main (6a4f5e4, md5 `16b87e048b60b355693e5a50416d456d`), and callers use only its `update(session_id, slot, value)` entry point. The lock is a plain `mkdir <id>.json.lock` with an `owner` file of `<epoch seconds> <token>`; the record is staged as `<id>.json.<token>.tmp` beside it and renamed into place. External writers set `purpose` as a plain member under the same lock. `test/test_label.lua` and the README now describe these semantics. This supersedes 2026-12-03-turnstile, 2026-12-03-envelope, 2026-12-03-bucket and 2026-12-03-acorn.

## Alternatives Considered
- Keep this repository's helper and align only its lock with the siblings: still a second implementation that drifts, and the shared header asks for a verbatim copy.

## Consequences
- Fixes to label composition land in rex-pr-emoji first, then get copied here unchanged.
- The lock directory is no longer created with mode 700; that trade-off is accepted by copying the shared helper verbatim.
- A Rex reply or save lost after a successful set is no longer journalled; the next update compares the live label against `written`, so it may read the applied write as a manual rename. A rename that lands between the set and the follow-up read is recorded as `written` and goes unnoticed.
- Foreign members are re-encoded through `rex.json` instead of kept as original text, so JSON nulls and the array-or-object form of empty tables follow Rex's encoder.
