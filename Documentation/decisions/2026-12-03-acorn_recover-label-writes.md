---
title: Recover interrupted Rex label writes
id: 2026-12-03-acorn
date: 2026-12-03
areas: [rex, labels]
references: [2026-12-03-turnstile, 2026-12-07-trellis]
tldr: Record the intended label separately so a retry can recover a write Rex already applied.
---

## Context

Rex can apply a label before the helper receives the response or replaces the shared JSON record. A retry used to interpret the difference from `written` as a manual rename.

## Decision

`label.lua` saves the proposed label fields in a per-session pending file before calling Rex and records the setter revision when available. Under the existing directory lock, the next update can confirm the pending label against the live label or use the acknowledged write as the baseline for detecting a later rename. Recovery merges the label fields with the foreign JSON members in the current record.

## Alternatives Considered

A temporary file inside the lock directory was used to stage the replacement. Normal error cleanup could discard it after a successful Rex write.

## Consequences

- A failed read or final rename keeps the committed record intact and makes the applied write recoverable.
- Stale-lock recovery keeps the pending file beside the record so it remains available to the next update.
- When Rex restores a generated default, its setter exposes the revision and the subsequent view exposes the text. The helper can confirm the default when those revisions match.
