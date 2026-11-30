ASR_RunRecorderDB = {
["schema"] = 3,
["version"] = "1.2.0",
["runs"] = {
{
["schema"] = 3,
["id"] = "azs:rSYN002",
["addon"] = "1.2.0",
["gameVersion"] = "0.8.4",
["serverBuild"] = "0.8.4",
["startReason"] = "playing",
["character"] = { ["name"] = "anon_abc123def", ["class"] = "shaman", ["hero"] = "anon_abc123def" },
["zone"] = { ["zone"] = "dragon_soul", ["zname"] = "Dragon Soul", ["diff"] = "Normal", ["dt"] = 0, ["class"] = "shaman", ["hero"] = "anon_abc123def" },
["start"] = {
  ["t"] = 0,
  ["run"] = { ["t"] = 0, ["ph"] = "ready", ["lvl"] = 1, ["kills"] = 0, ["dealt"] = 0 },
  ["meter"] = { { ["name"] = "Shock", ["dmg"] = 100, ["dps"] = 10, ["share"] = 1, ["spell"] = 1 } },
},
["snapshots"] = {
{ ["t"] = 0, ["reason"] = "tick", ["run"] = { ["t"] = 0, ["ph"] = "playing", ["lvl"] = 1, ["kills"] = 10, ["dealt"] = 0 } },
{ ["t"] = 60, ["reason"] = "level", ["run"] = { ["t"] = 60, ["ph"] = "playing", ["lvl"] = 4, ["kills"] = 40, ["dealt"] = 600000 } },
{ ["t"] = 180, ["reason"] = "level", ["run"] = { ["t"] = 180, ["ph"] = "playing", ["lvl"] = 8, ["kills"] = 80, ["dealt"] = 1800000 } },
{ ["t"] = 480, ["reason"] = "level", ["run"] = { ["t"] = 480, ["ph"] = "playing", ["lvl"] = 12, ["kills"] = 120, ["dealt"] = 4800000 } },
{ ["t"] = 900, ["reason"] = "level", ["run"] = { ["t"] = 900, ["ph"] = "playing", ["lvl"] = 15, ["kills"] = 150, ["dealt"] = 9000000 } },
{ ["t"] = 900, ["reason"] = "end", ["run"] = { ["t"] = 900, ["ph"] = "victory", ["lvl"] = 15, ["kills"] = 150, ["dealt"] = 9000000 } },
},
["events"] = {
{ ["t"] = 60, ["kind"] = "level", ["lvl"] = 4, ["from"] = 1 },
{ ["t"] = 180, ["kind"] = "level", ["lvl"] = 8, ["from"] = 4 },
{ ["t"] = 480, ["kind"] = "level", ["lvl"] = 12, ["from"] = 8 },
{ ["t"] = 900, ["kind"] = "level", ["lvl"] = 15, ["from"] = 12 },
{ ["t"] = 900, ["kind"] = "end", ["result"] = "victory" },
},
["ended"] = { ["reason"] = "azsend", ["result"] = "victory", ["t"] = 900,
  ["summary"] = { ["result"] = "victory", ["t"] = 900, ["lvl"] = 15, ["kills"] = 150, ["dealt"] = 9000000 } },
["snapshotCount"] = 6,
["truncated"] = false,
}
}
}
