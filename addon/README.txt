ASR Run Recorder 1.2.0
======================

A small volunteer add-on for Azeroth Survivors Reborn. It records your runs
so the development team can look at real balance data: how far each class
gets by the minute, damage at each hero level, and which level-up cards
were offered and picked.

It only records. It does not change combat, the HUD, or the run, and it
does not send anything by itself. You choose whether to share a log file.

Recording is off until you opt in once. The first time you log in you will
see a short notice of exactly what is collected. Type /asrrec on to start,
or click Start recording. You can type /asrrec off at any time.

Install
-------

1. Close the game, or log out to the character screen.
2. Copy the ASR_RunRecorder folder into:

     <your ASR install>\Interface\AddOns\ASR_RunRecorder

   You should end up with:

     Interface\AddOns\ASR_RunRecorder\ASR_RunRecorder.toc
     Interface\AddOns\ASR_RunRecorder\ASR_RunRecorder.lua
     Interface\AddOns\ASR_RunRecorder\README.txt

3. Log in. The add-on needs the game's built-in AzerothSurvivorsAPI, which
   is already in a normal install.

4. Read the notice, then type /asrrec on (or click Start recording).
   Type /asrrec status to confirm it is recording.

Saving a run (important)
------------------------

The game only writes this log when you type /reload, log out, or exit
normally. If you force-close the game, the run can be lost.

After a run ends, the add-on reminds you in chat (and with a small banner
you can click away). You can keep playing more runs first — they all save
together on the next /reload or logout.

To checkpoint mid-run, type /reload. The add-on will reattach to the same
run and keep recording.

How to send a log
-----------------

The easiest file to send is a run-only export (no settings, no name-salt):

1. Finish your run (or a session of runs).
2. Type /asrrec export
3. Type /reload or log out.
4. Send this file:

     <your ASR install>\WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorderExport.lua

You can also send the full log instead:

     WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorder.lua

<ACCOUNT> is the account folder the game created (often your login name).
If you are not sure, search the install for ASR_RunRecorderExport.lua or
ASR_RunRecorder.lua. You can rename the file before you send it; the
folder name is your account name and is not stored inside the export.

Do not edit the file while the game is still running — the game will
overwrite it on the next logout.

Commands
--------

  /asrrec              or  /asrrec status
  /asrrec on           Opt in (the first time) and start recording
  /asrrec off          Stop recording. You can turn it back on later.
  /asrrec export       Prepare a shareable file with only run data
  /asrrec export last  Export only the most recent run
  /asrrec last         Short recap of the current or most recent run
  /asrrec mark <note>  Tag this moment (for example: deathwing landed)
  /asrrec save         Show the "how to save and send" reminder again
  /asrrec clear        Drop stored runs (keeps a run still in progress)
  /asrrec names on     Include your character and realm name in new runs
  /asrrec names off    Hash names again (this is the default)
  /asrrec interval <seconds>   Snapshot interval, 5-30, default 8

What it records
---------------

Every run is stamped with the game version (the patch the run played on)
and this add-on's version, so later patches are not mixed together.

- Class, race, hero, talent build, difficulty, affixes, and versions
- Outcome, run time, level, kills, gold, and damage dealt and taken
- Periodic snapshots (every 8 seconds by default) plus a snapshot on each
  level-up, boss kill, gear or spell-rank change, and run end
- Damage / healing meters at those times (so DPS can be read by hero level)
- Cards offered and what you did with them (pick, skip, reroll, banish,
  or put them away), including jewelry chests
- Worn jewelry and armor, set piece counts, and active powers

It keeps the last 12 runs. Very long runs may drop some of the older
periodic snapshots, but level-ups, boss kills, and card choices are kept.

A full field-by-field list is in DATA_COLLECTED.md (on the project's
GitHub page).

Privacy
-------

By default your character name and realm are replaced with a short
anonymous id (for example anon_a3f2c1d9). The same character keeps the
same id in this add-on, so several runs from you can still be grouped
without showing your name.

Class, race, hero, and talent build are always stored, because that is
the balance data we need.

The add-on does not record your account name, chat, friends list, or
position on the map. Nothing is uploaded. If you want your name included
(for example so we can credit you or follow up), type /asrrec names on
before the run.

If you already recorded runs with names on and then turn names off, those
stored names are hashed. Turning names on later cannot recover a name
that was already hashed. The export file does not include the name-salt
or your settings.

Questions
---------

Type /asrrec status in-game if you are not sure it is recording. Thank
you for helping us balance the game.
