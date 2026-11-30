ASR_RunRecorderDB = {
["schema"] = 2,
["version"] = "1.1.0",
["salt"] = "should-not-appear",
["runs"] = {
{
["schema"] = 3,
["id"] = "azs:rSYN001",
["addon"] = "1.1.0",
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
{ ["t"] = 120, ["reason"] = "level", ["run"] = { ["t"] = 120, ["ph"] = "playing", ["lvl"] = 4, ["kills"] = 40, ["dealt"] = 80000 } },
{ ["t"] = 120, ["reason"] = "end", ["run"] = { ["t"] = 120, ["ph"] = "dead", ["lvl"] = 4, ["kills"] = 40, ["dealt"] = 80000 } },
},
["events"] = {
{ ["t"] = 120, ["kind"] = "level", ["lvl"] = 4, ["from"] = 1 },
{ ["t"] = 120, ["kind"] = "end", ["result"] = "dead" },
},
["ended"] = { ["reason"] = "azsend", ["result"] = "dead", ["t"] = 120,
  ["summary"] = { ["result"] = "dead", ["t"] = 120, ["lvl"] = 4, ["kills"] = 40, ["dealt"] = 80000 } },
["snapshotCount"] = 3,
["truncated"] = false,
}
}
}
