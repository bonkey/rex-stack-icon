---
title: Serialize Rex session label updates
id: 2026-12-03-turnstile
date: 2026-12-03
areas: [rex, labels]
references: [2026-12-03-acorn, 2026-12-03-bucket, 2026-12-07-trellis]
tldr: One directory lock per session protects the live label update and its JSON record.
---

## Context

The stack icon, PR emoji, and file manager title can update the same Rex session independently. A read followed by a write must preserve the other plugins’ slots.

## Decision

`label.lua` takes a directory lock keyed by session ID before it reads the record or calls Rex. It stages the JSON inside that lock directory, applies the change to the live label when needed, and atomically renames the staged file over the record on the same filesystem. The live label read after a setter accounts for Rex trimming the text or restoring a default label.

## Alternatives Considered

The GitHub repositories for all three plugins were checked for an existing helper. Each contained a README and license.

## Consequences

- Concurrent writers for different sessions can proceed independently.
- Contending writers wait briefly and get an error if the lock stays busy. A killed writer can leave a lock that requires the recovery documented in the README.
- A Rex failure leaves the existing record intact. A failure during the final rename can leave the live label ahead of the record and is returned to the caller.
