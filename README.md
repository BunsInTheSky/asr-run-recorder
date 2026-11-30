# ASR Run Recorder

A volunteer run logger for [Azeroth Survivors Reborn](https://azreborn.com/).
It records a run in the background so the development team can look at
real balance data: how far each class gets by the minute, damage at each
hero level, and which level-up cards were offered and picked.

The add-on does not change combat, the HUD, or the run. It does not send
anything by itself. You opt in, play as usual, and only share a file if
you want to.

Source is published here so you can read it before you install it.

## For players

### Install

1. Close the game, or log out to the character screen.
2. Copy the `addon` folder so it becomes:

       Interface\AddOns\ASR_RunRecorder\ASR_RunRecorder.toc
       Interface\AddOns\ASR_RunRecorder\ASR_RunRecorder.lua

   You can also install from the zip on a release: it already has the
   folder named `ASR_RunRecorder`.

3. Log in. You will see a short notice of what is collected. Recording
   stays off until you type `/asrrec on` or click **Start recording**.
4. Type `/asrrec status` to confirm.

### Save and send a log

The game only writes the file when you type `/reload`, log out, or exit
normally. Force-closing the client can lose the run. You can play several
runs first — they all save together.

When you are ready to share:

1. Type `/asrrec export`
2. Type `/reload` or log out
3. Send this file (you can rename it first):

       WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorderExport.lua

That export has only run data. It does not include your settings or the
name-salt used to hash your character name.

A full field list is in [DATA_COLLECTED.md](DATA_COLLECTED.md).

### Commands

| Command | What it does |
| --- | --- |
| `/asrrec` or `/asrrec status` | On/off, whether a run is being recorded |
| `/asrrec on` | Opt in (the first time) and start recording |
| `/asrrec off` | Stop recording |
| `/asrrec export` | Prepare the shareable run-only file |
| `/asrrec export last` | Export only the most recent run |
| `/asrrec last` | Short recap of the current or most recent run |
| `/asrrec names on` / `off` | Include or hash your character name |
| `/asrrec save` | Show the save reminder again |
| `/asrrec mark <note>` | Tag this moment in the current run |

Character names are hashed by default. Class, build, and the rest of the
balance data are always stored if you have opted in.

## For the team: aggregating submitted logs

`tools/aggregate_runlogs.py` reads a folder of submitted
`ASR_RunRecorder.lua` or `ASR_RunRecorderExport.lua` files and writes:

- `runs_summary.csv`
- `level_by_minute_per_class.csv`
- `dps_by_hero_level_per_class.csv`
- `cards_offered_vs_picked.csv`
- `versions.csv` (how many runs per game version and add-on version)
- `validation.csv` (malformed or skipped files)
- `asr_run_aggregate.xlsx` (the same tables in one workbook)
- `runs.json`

Runs are deduped by run id (the most complete copy is kept) and grouped
by game version so patches are not mixed. Unhashed character names are
redacted in the output unless you pass `--keep-names`.

It needs only Python 3. No extra packages.

### Windows

1. Install Python 3 from https://www.python.org/downloads/ and tick
   **Add python.exe to PATH**.
2. Double-click `tools\aggregate_runlogs.bat`, or drop a folder of logs
   onto it, or from a command prompt:

       tools\aggregate_runlogs.bat C:\Users\You\Downloads\asr-logs --out C:\Users\You\Desktop\asr-out

### macOS / Linux

```
python3 tools/aggregate_runlogs.py ./submitted-logs --out ./asr-out
```

## License

[MIT License](LICENSE). Copyright 2026 Matthew Carney (Creamybuns).

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
