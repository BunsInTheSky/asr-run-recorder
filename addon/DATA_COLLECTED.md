# What ASR Run Recorder collects

This is the exact data the add-on can store when you opt in. Nothing is
sent automatically. You choose whether to share a file, and you can turn
recording off at any time with `/asrrec off`.

The game only writes the file when you type `/reload`, log out, or exit
normally.

## Versions, on every run

Every recorded run is stamped with:

- **gameVersion** — the patch that run was played on (from the server
  build, for example `0.8.5`). If the client has not advertised a build
  yet, this is `unknown`.
- **addon** — the Run Recorder version that wrote the record (for
  example `1.2.0`).
- **serverBuild** and **serverProto** — the same server build, plus the
  protocol number, when the client has them.
- **schema** — the record layout version.

This is so later patches are not mixed with earlier ones.

## What is recorded about a run

- **id** — the run id the game already uses (for example `azs:r71574790`).
- **startedAt** / **ended.at** — local date and time on your computer.
- **startReason** / **ended.reason** / **ended.result** — how recording
  started (movement, the run going live, a `/reload` mid-run) and how it
  ended (victory, dead, left, stopped).
- **class, race, hero, gender**, and the talent build string the client
  already has.
- **zone** — map, zone name, planned length, difficulty, heroic level,
  and affixes.
- **Run totals**, snapshotted over time: clock, phase, level, kills,
  elites / guardians / bosses, gold, caches, health, XP, damage dealt
  and taken, and similar run counters the game already shows.
- **Stats** from the character pane (including jewelry shares) and the
  Reborn percent stats, plus current stat caps.
- **Spells and ranks** on the action bar, and (when requested) learned
  abilities including passives.
- **Jewelry and armor**, including set name, rarity, star count, and
  detected set-bonus piece counts.
- **Active powers** shown on the character sheet.
- **Meters** — damage, healing, boss-fight, and damage taken, as the
  same per-skill rows the in-game meter already shows.
- **Events** — level-ups, boss kills, phase changes, and optional notes
  you type with `/asrrec mark`.
- **Cards** — each hand you were offered (level-up or jewelry), and
  whether you picked, skipped, rerolled, banished, or put the hand away.
  For a pick or banish, the chosen card is stored.

Snapshots are taken every 8 seconds by default, and also on level-up,
boss kill, a gear or spell-rank change, a mark, and run end. After the
first snapshot, only fields that changed are stored, so the file stays
smaller.

The add-on keeps the last 12 runs. Very long runs may drop older periodic
snapshots; level-ups, boss kills, and card choices are kept.

## What is not recorded

- Your account name (it may appear in the folder path on your disk; you
  can rename the file before you send it). The export file does not
  include it.
- Chat, whispers, friends, guild, or mail.
- Where you stood on the map.
- A hit-by-hit combat log.
- The name-salt used to hash your character name, or your other
  add-on settings, when you use `/asrrec export`.

## Names and privacy

By default your character name and realm are stored as a short anonymous
id such as `anon_a3f2c1d9`. The same character keeps the same id in this
add-on, so several of your runs can still be grouped without showing
your name.

Class, race, hero, and talent build are always stored; that is the
balance data.

If you want your name included, type `/asrrec names on` before the run.
`/asrrec names off` hashes names again and anonymizes already stored
names. A name that has already been hashed cannot be recovered.

## The two files

After `/reload` or logout:

- `WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorder.lua` — the full
  log, including your settings (and the name-salt used for hashing).
- `WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorderExport.lua` —
  written after `/asrrec export`. This is the file we prefer you send.
  It uses format `asr-run-export` version 1 and contains only run
  records, plus the add-on version and the time you exported.

## Field list (for developers)

### Top-level export (`ASR_RunRecorderExport`)

`format` (`asr-run-export`), `formatVersion` (1), `addon`, `schema`,
`exportedAt`, `runs`.

### Each run

`schema`, `addon`, `gameVersion`, `serverBuild`, `serverProto`, `id`,
`startedAt`, `startReason`, `names` (whether this run stored a real
name), `character`, `zone`, `talents`, `talentClass`, `start`,
`snapshots`, `events`, `cards`, `snapshotCount`, `truncated`,
`ticksDropped`, `eventsDropped`, `cardsDropped`, `ended`.

### `character`

`name`, `realm` (only when names are on), `class`, `className`, `race`,
`raceName`, `gender`, `hero`.

### `zone`

`run`, `map`, `zone`, `zname`, `zsub`, `len`, `class`, `cname`, `race`,
`rname`, `dt`, `diff`, `heroic`, `aff`, `affixes`, `hub`, `hero`,
`gender`.

### Snapshot `run` counters

`t`, `ph`, `sl`, `lvl`, `kills`, `gold`, `cache`, `hp`, `hpm`, `xp`,
`xpn`, `rr`, `endless`, `sh`, `rrc`, `chest`, `nbn`, `lives`, `endl`,
`won`, `ek`, `gk`, `bk`, `ck`, `ge`, `dealt`, `taken`, `en`, `enm`,
`el`, `ela`, `ga`, `lairs`, `bs`, `bt`, `fin`, `left`, `nb`, `nbin`,
`nbat`, `nbs`, `nbm`, `nbc`, `bo`, `gt`, `ca`, `gu`, `quit`, `rift`,
`proc`, `pv`, `pm`, `bsh`, `bsl`.

Position (`px` / `py`) is not stored.

### Other snapshot sections

- `stats`, `runstats`, `caps` — the values from `AZS_STATS`,
  `AZS_RUNSTATS`, and `AZS_CAPS`.
- `spells` — `key`, `spell`, `rank`, `cd`, `cdmax`.
- `abilities` — `key`, `spell`, `rank`, `passive`, `kind`, `cd`,
  `cdmax`, `name`.
- `gear` — `slot`, `rarity`, `bonus`, `amount`, `name`, `text`.
- `armor` — `slot`, `rarity`, `stars`, `name`, `set`, `stats`.
- `sets` — derived piece counts and bonus text: `name`, `rarity`, `n`,
  `of`, `pieces`, `bonuses`.
- `powers` — `name`, `text`.
- `meter`, `healing`, `bossmeter` — `name`, `dmg`, `dps`, `share`,
  `proc`, `spell`.
- `taken` — `source`, `dmg`.

### `cards[]` entries

`t`, `action` (`offer`, `pick`, `skip`, `reroll`, `banish`, `close`),
`n`, `kind`, `src`, `lvl`, `sl`, `slm`, `rr`, `rc`, `bn`, `sk`,
`index`, `cards` / `offered` (the hand), `card` (the chosen row).

Spell cards store `key`, `spell`, `rank`, `rarity`, `new`, `lines`,
`name`, `tip`. Jewelry cards store `mode`, `rarity`, `icon`, `name`,
`effect`, `detail`, `note`, `slot`.
