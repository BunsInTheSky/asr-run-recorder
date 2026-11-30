# Changelog

## 1.2.0 — 30 November 2026

- Recording is off until the player opts in once. A first-load notice
  explains what is collected. `/asrrec on` consents and starts;
  `/asrrec off` stops at any time.
- Every run is stamped with `gameVersion` (the patch the run played on)
  and `addon` (this add-on's version). Missing values are filled from
  the server build where possible, otherwise `unknown`.
- `/asrrec export` (or `/asrrec export last`) prepares a separate
  SavedVariables file with only run data: no settings and no name-salt.
  The format is `asr-run-export` version 1. A short in-game recap shows
  the file path.
- Added `DATA_COLLECTED.md` and an aggregator script that turns a folder
  of submitted logs into CSVs and one spreadsheet, grouped by game
  version and deduped by run id.

## 1.1.0 — 30 November 2026

- Records each card hand and the action taken (pick, skip, reroll,
  banish, or close).
- Character and realm names are hashed by default (`/asrrec names on`
  includes the real name on new runs).
- After a run, a reminder tells you to `/reload` or log out so the file
  is written.

## 1.0.1 — 29 November 2026

- Stopped empty duplicate records on the death/victory screen.
- Ignored cooldown-only spell lines so logs stay smaller.

## 1.0.0 — 29 November 2026

- First recorder: run stats, spells, gear, set bonuses, and meters.
