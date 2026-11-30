ASR_RunRecorderExport = {
["format"] = "asr-run-export",
["formatVersion"] = 1,
["addon"] = "1.2.0",
["runs"] = {
{
["schema"] = 3,
["id"] = "azs:rSYN001",
["addon"] = "1.2.0",
["gameVersion"] = "0.8.5",
["serverBuild"] = "0.8.5",
["startReason"] = "playing",
["character"] = { ["name"] = "Testpal", ["class"] = "paladin", ["hero"] = "Testpal" },
["zone"] = { ["zone"] = "dragon_soul", ["zname"] = "Dragon Soul", ["diff"] = "Normal", ["dt"] = 0, ["class"] = "paladin", ["hero"] = "Testpal" },
["start"] = {
  ["t"] = 0,
  ["run"] = { ["t"] = 0, ["ph"] = "ready", ["lvl"] = 1, ["kills"] = 0, ["dealt"] = 0 },
  ["meter"] = { { ["name"] = "Shock", ["dmg"] = 100, ["dps"] = 10, ["share"] = 1, ["spell"] = 1 } },
},
["snapshots"] = {
{ ["t"] = 0, ["reason"] = "tick", ["run"] = { ["t"] = 0, ["ph"] = "playing", ["lvl"] = 1, ["kills"] = 10, ["dealt"] = 0 } },
{ ["t"] = 60, ["reason"] = "level", ["run"] = { ["t"] = 60, ["ph"] = "playing", ["lvl"] = 3, ["kills"] = 30, ["dealt"] = 60000 } },
{ ["t"] = 120, ["reason"] = "level", ["run"] = { ["t"] = 120, ["ph"] = "playing", ["lvl"] = 5, ["kills"] = 50, ["dealt"] = 120000 } },
{ ["t"] = 300, ["reason"] = "level", ["run"] = { ["t"] = 300, ["ph"] = "playing", ["lvl"] = 8, ["kills"] = 80, ["dealt"] = 300000 } },
{ ["t"] = 600, ["reason"] = "level", ["run"] = { ["t"] = 600, ["ph"] = "playing", ["lvl"] = 10, ["kills"] = 100, ["dealt"] = 600000 } },
{ ["t"] = 600, ["reason"] = "end", ["run"] = { ["t"] = 600, ["ph"] = "victory", ["lvl"] = 10, ["kills"] = 100, ["dealt"] = 600000 } },
},
["events"] = {
{ ["t"] = 60, ["kind"] = "level", ["lvl"] = 3, ["from"] = 1 },
{ ["t"] = 120, ["kind"] = "level", ["lvl"] = 5, ["from"] = 3 },
{ ["t"] = 300, ["kind"] = "level", ["lvl"] = 8, ["from"] = 5 },
{ ["t"] = 600, ["kind"] = "level", ["lvl"] = 10, ["from"] = 8 },
{ ["t"] = 600, ["kind"] = "end", ["result"] = "victory" },
},
["cards"] = {
{ ["t"] = 20, ["action"] = "offer", ["n"] = 1, ["kind"] = "spell", ["lvl"] = 2,
  ["cards"] = {
    { ["key"] = "holy_shock", ["spell"] = 101, ["rank"] = 2, ["rarity"] = 1, ["name"] = "Holy Shock" },
    { ["key"] = "consecration", ["spell"] = 102, ["rank"] = 2, ["rarity"] = 0, ["name"] = "Consecration" },
  }
},
{ ["t"] = 21, ["action"] = "pick", ["n"] = 1, ["kind"] = "spell", ["lvl"] = 2, ["index"] = 1,
  ["card"] = { ["key"] = "holy_shock", ["spell"] = 101, ["rank"] = 2, ["rarity"] = 1, ["name"] = "Holy Shock" },
},
},
["ended"] = { ["reason"] = "azsend", ["result"] = "victory", ["t"] = 600,
  ["summary"] = { ["result"] = "victory", ["t"] = 600, ["lvl"] = 10, ["kills"] = 100, ["dealt"] = 600000 } },
["snapshotCount"] = 6,
["truncated"] = false,
}
}
}
