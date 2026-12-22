# ADR-0004: History in SQLite, behind a port

**Status:** Accepted
**Date:** 2026-12-22
**Deciders:** Pedro Barbosa

## Context

Phase 5 needs to remember what the tool suggested and what was actually published, so that
engagement rules (4b, 4c) can be calibrated and Phases 6–7 have data to work with. Constraints:

- It runs on one laptop, for one person, often offline, on a slow machine with little RAM to spare.
- The core (`lib/`) must stay framework-free (ADR-0001) and test in milliseconds without a database.
- ADR-0002 picked Rails partly because ActiveRecord would be ready for this phase.

## Decision

1. **Storage: SQLite through ActiveRecord.** One file per environment in `storage/`, created and
   migrated by `bin/rails db:prepare` when the API starts. No database server, no extra container.
2. **A history port in the core**, like the LLM port. `lib/linkedin_poster/history/memory.rb` documents
   the contract (`create`, `find`, `update`, `since`, `recent`, errors under `History::Error`) and ships
   an in-memory store. `app/repositories/active_record_history.rb` implements it with ActiveRecord and
   is the only code that touches the `Suggestion` model.
3. **One shared contract test** (`test/history/history_contract.rb`) that both stores must pass.
4. **Services stay pure:** `RecordSuggestion`, `PublishSuggestion` and `HistoryStats` receive a store
   and work with `Domain::HistoryEntry`, never with ActiveRecord objects.
5. **History is a bonus:** if saving fails, the suggestion is still returned (with `id: null`).

## Options considered

| Option | For | Against |
| --- | --- | --- |
| **SQLite + port (chosen)** | Zero setup, one file, plain SQL when needed, ActiveRecord migrations | One writer at a time (fine for one user) |
| Postgres in Docker | What production apps use | Another container and ~100 MB RAM on a machine that already struggles with the AI |
| JSON file | Simplest | No queries, no migrations, corrupts on concurrent writes |
| ActiveRecord straight in services | Less code | Core would need Rails and a database to test; breaks ADR-0001 |

## Consequences

- Core tests still run with no database (`History::Memory`); Rails tests check the SQLite store
  against the same contract.
- Moving to Postgres later is a `database.yml` change plus running the migrations; the port means no
  service changes.
- The database file is personal data: ignored by git and by the Docker image, kept on your disk
  through the project folder mount.
