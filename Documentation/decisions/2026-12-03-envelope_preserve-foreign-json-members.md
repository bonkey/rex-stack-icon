---
title: Preserve JSON fields owned by other plugins
id: 2026-12-03-envelope
date: 2026-12-03
areas: [rex, labels]
references: [2026-12-07-trellis]
tldr: Carry other plugins’ JSON members through each session label update as original text.
---

## Context

The worktree opener and other producers can store data in the shared session label record. Rex’s Lua JSON conversion drops nulls and can collapse an empty array into an empty object.

## Decision

`label.lua` validates the record with `rex.json` and uses its decoded values for the label fields. It carries the original JSON for the remaining top-level members into the replacement record, including `purpose`.

## Alternatives Considered

Encoding the entire decoded record back through `rex.json` was evaluated first. That approach can change values that belong to another producer.

## Consequences

- Other producers can store nested arrays and nulls without losing them during a label update.
- The helper scans the validated record for top-level member boundaries and delegates JSON value conversion to Rex.
