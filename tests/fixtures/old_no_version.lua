ASR_RunRecorderDB = { ["runs"] = { {
["schema"] = 3,
["id"] = "azs:rSYN003",
["startReason"] = "playing",
["character"] = { ["name"] = "Spark", ["class"] = "mage", ["hero"] = "Spark" },
["zone"] = { ["zone"] = "dragon_soul", ["zname"] = "Dragon Soul", ["diff"] = "Normal", ["dt"] = 0, ["class"] = "mage", ["hero"] = "Spark" },
["start"] = {
  ["t"] = 0,
  ["run"] = { ["t"] = 0, ["ph"] = "ready", ["lvl"] = 1, ["kills"] = 0, ["dealt"] = 0 },
  ["meter"] = { { ["name"] = "Shock", ["dmg"] = 100, ["dps"] = 10, ["share"] = 1, ["spell"] = 1 } },
},
["snapshots"] = {
{ ["t"] = 0, ["reason"] = "tick", ["run"] = { ["t"] = 0, ["ph"] = "playing", ["lvl"] = 1, ["kills"] = 10, ["dealt"] = 0 } },
{ ["t"] = 120, ["reason"] = "level", ["run"] = { ["t"] = 120, ["ph"] = "playing", ["lvl"] = 3, ["kills"] = 30, ["dealt"] = 60000 } },
{ ["t"] = 300, ["reason"] = "level", ["run"] = { ["t"] = 300, ["ph"] = "playing", ["lvl"] = 6, ["kills"] = 60, ["dealt"] = 150000 } },
{ ["t"] = 300, ["reason"] = "end", ["run"] = { ["t"] = 300, ["ph"] = "dead", ["lvl"] = 6, ["kills"] = 60, ["dealt"] = 150000 } },
},
["events"] = {
{ ["t"] = 120, ["kind"] = "level", ["lvl"] = 3, ["from"] = 1 },
{ ["t"] = 300, ["kind"] = "level", ["lvl"] = 6, ["from"] = 3 },
{ ["t"] = 300, ["kind"] = "end", ["result"] = "dead" },
},
["ended"] = { ["reason"] = "azsend", ["result"] = "dead", ["t"] = 300,
  ["summary"] = { ["result"] = "dead", ["t"] = 300, ["lvl"] = 6, ["kills"] = 60, ["dealt"] = 150000 } },
["snapshotCount"] = 4,
["truncated"] = false,
} } }
