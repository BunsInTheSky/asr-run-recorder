-- ASR Run Recorder 1.2.0
-- A volunteer run logger for Azeroth Survivors Reborn.
--
-- It listens to the official AzerothSurvivorsAPI / AzerothSurvivors globals
-- (AZS_STATS, AZS_CAPS, AZS_RUN, AZS_SPELLS, AZS_METER, AZS_CARDS, ...) and
-- writes a compact record of each run into SavedVariables. After a run,
-- type /reload or log out so the client writes the file, then send:
--   WTF\Account\<ACCOUNT>\SavedVariables\ASR_RunRecorder.lua
--
-- Load order: ## Dependencies: AzerothSurvivorsAPI, so this file runs after
-- the API (and after AzerothSurvivors, which the API itself depends on).
-- Interface 30300: 3.3.5a handler arguments, never the 1.12 arg1 globals.
-- OnUpdate is a throttled accumulator and is only enabled while a run is
-- pending or being recorded.
--
-- Privacy: recording is off until the player opts in once.
-- Character and realm names are hashed by default. Use
-- /asrrec names on if you want your name included.

local ADDON = "ASR_RunRecorder";
local VERSION = "1.2.0";
local SCHEMA = 3;

-- Caps keep SavedVariables small so the client does not stall on login.
local MAX_RUNS = 12;
local MAX_TICKS = 360;          -- periodic snapshots kept per run (8 s * 360 ≈ 48 min)
local MAX_EVENTS = 200;         -- level-ups, boss kills, marks, phase changes
local MAX_CARDS_LOG = 600;      -- offered hands and picks (endless runs can deal many)
local MIN_INTERVAL = 5;
local MAX_INTERVAL = 30;
local DEFAULT_INTERVAL = 8;

local PREFIX = "|cff7ec8e3ASR rec|r: ";

local getn = table.getn or function(t) return #t end;

-- ─── Chat and small helpers ──────────────────────────────────────────────────

local function Chat(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg));
	end
end

local function Num(v)
	return tonumber(v) or 0;
end

local function SafeCall(fn, ...)
	if type(fn) ~= "function" then
		return nil;
	end
	local ok, a, b, c = pcall(fn, ...);
	if ok then
		return a, b, c;
	end
	return nil;
end

-- Copy only number / string / boolean values (and one level of the same).
local function CopyPlain(t)
	if type(t) ~= "table" then
		return nil;
	end
	local out = {};
	for k, v in pairs(t) do
		local typ = type(v);
		if typ == "number" or typ == "string" or typ == "boolean" then
			out[k] = v;
		end
	end
	return out;
end

-- Copy a list of rows, keeping only simple fields (drops functions, frames, icons).
local function CopyRows(list, fields)
	if type(list) ~= "table" then
		return {};
	end
	local out = {};
	for i = 1, getn(list) do
		local src = list[i];
		if type(src) == "table" then
			local row = {};
			if fields then
				for j = 1, getn(fields) do
					local k = fields[j];
					local v = src[k];
					local typ = type(v);
					if typ == "number" or typ == "string" or typ == "boolean" then
						row[k] = v;
					end
				end
			else
				row = CopyPlain(src) or {};
			end
			out[i] = row;
		end
	end
	return out;
end

-- Deep comparison of plain trees (numbers, strings, booleans, lists of the same).
-- Used so diffs stay quiet when a nested table (set bonuses, meter rows) is rebuilt
-- with the same values.
local function DeepEqual(a, b)
	if a == b then
		return true;
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false;
	end
	for k, v in pairs(a) do
		if not DeepEqual(v, b[k]) then
			return false;
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false;
		end
	end
	return true;
end

local function Fill(text, vars)
	if not text then
		return "";
	end
	return (string.gsub(text, "{(%w+)}", function(k)
		local v = vars and vars[k];
		return v ~= nil and tostring(v) or "";
	end));
end

-- ─── Database ────────────────────────────────────────────────────────────────

-- The SavedVariables table. The client loads it before ADDON_LOADED and writes
-- it on logout / a clean exit. We only mutate it in place.
ASR_RunRecorderDB = ASR_RunRecorderDB or {};

local db;
local current;          -- the run record being written, or nil
local lastSnap;         -- last full snapshot, for diffs
local lastEndedId;      -- id of the run we last closed (1.0.1: no ghost records after a death)
local lastLvl, lastBosses;
local lastSched;        -- schedule state by index, to detect kills
local pending;          -- waiting for first movement / playing after AZSZONE
local awaitingRunLine;  -- true after AZSZONE until the matching AZSRUN arrives
local startPos;         -- { x, y } when pending began
local tickAcc = 0;
local frame;
local reminderFrame;
local lastOffer;        -- last copied card hand, for matching a pick/skip/reroll
local lastOfferN = 0;   -- incrementing offer id on the current run
local dirty;            -- true until logout / reload writes SavedVariables
local ShowOptInNotice, HideOptIn, ConsentAndEnable;

local RUN_KEYS = {
	"t", "ph", "sl", "lvl", "kills", "gold", "cache", "hp", "hpm", "xp", "xpn",
	"rr", "endless", "sh", "rrc", "chest", "nbn", "lives", "endl", "won",
	"ek", "gk", "bk", "ck", "ge", "dealt", "taken",
	"en", "enm", "el", "ela", "ga", "lairs",
	"bs", "bt", "fin", "left", "nb", "nbin", "nbat", "nbs", "nbm", "nbc",
	"bo", "gt", "ca", "gu", "quit", "rift",
	"proc", "pv", "pm", "bsh", "bsl",
};

local SPELL_FIELDS = { "key", "spell", "rank", "cd", "cdmax" };
local ABILITY_FIELDS = { "key", "spell", "rank", "passive", "kind", "cd", "cdmax", "name" };
local GEAR_FIELDS = { "slot", "rarity", "bonus", "amount", "name", "text" };
local ARMOR_FIELDS = { "slot", "rarity", "stars", "name", "set", "stats" };
local POWER_FIELDS = { "name", "text" };
local METER_FIELDS = { "name", "dmg", "dps", "share", "proc", "spell" };
local TAKEN_FIELDS = { "source", "dmg" };
local ZONE_KEYS = {
	"run", "map", "zone", "len", "class", "race", "dt", "diff", "aff",
	"zname", "zsub", "heroic", "affixes", "hub", "cname", "rname", "hero", "gender",
};
local HAND_KEYS = { "kind", "src", "lvl", "sl", "slm", "rr", "rc", "bn", "sk" };
local SPELL_CARD_FIELDS = { "key", "spell", "rank", "rarity", "new", "lines", "name", "tip" };
local JEWEL_CARD_FIELDS = { "mode", "rarity", "icon", "name", "effect", "detail", "note", "slot" };

local function ToHex8(n)
	local hex = "0123456789abcdef";
	local out = {};
	n = math.floor(tonumber(n) or 0);
	if n < 0 then
		n = 0;
	end
	for i = 8, 1, -1 do
		local d = n % 16;
		out[i] = string.sub(hex, d + 1, d + 1);
		n = math.floor(n / 16);
	end
	return table.concat(out);
end

local function HashText(s)
	-- djb2, 32-bit wrap. Stays inside exact integer range of a double.
	local h = 5381;
	s = tostring(s or "");
	for i = 1, string.len(s) do
		h = (h * 33 + string.byte(s, i)) % 4294967296;
	end
	return ToHex8(h);
end

local function NewSalt()
	local t = (time and time()) or 0;
	local g = (GetTime and GetTime()) or 0;
	if math.randomseed then
		math.randomseed(math.floor((t + g * 1000) % 2147483647));
	end
	local a = (math.random and math.random(0, 2147483647)) or t;
	local b = (math.random and math.random(0, 2147483647)) or g;
	return ToHex8(a) .. ToHex8(b);
end

local function AnonId(name, realm)
	if not db then
		return "anon_00000000";
	end
	if not db.salt or db.salt == "" then
		db.salt = NewSalt();
	end
	return "anon_" .. HashText((db.salt or "") .. "|" .. tostring(name or "") .. "@" .. tostring(realm or ""));
end

local function LooksHashed(name)
	return type(name) == "string" and string.find(name, "^anon_%x+$") ~= nil;
end

local function AnonymizeRun(run)
	if type(run) ~= "table" or type(run.character) ~= "table" then
		return;
	end
	local c = run.character;
	if LooksHashed(c.name) then
		c.realm = nil;
		return;
	end
	c.name = AnonId(c.name, c.realm);
	c.realm = nil;
end

local function AnonymizeStoredRuns()
	if not db or type(db.runs) ~= "table" then
		return;
	end
	for i = 1, getn(db.runs) do
		AnonymizeRun(db.runs[i]);
	end
end

local function Defaults()
	return {
		schema = SCHEMA,
		version = VERSION,
		consented = false,
		enabled = false,
		interval = DEFAULT_INTERVAL,
		names = false,
		runs = {},
	};
end

local function FillRunVersions(run)
	if type(run) ~= "table" then
		return;
	end
	if not run.addon or run.addon == "" then
		run.addon = VERSION;
	end
	if (not run.gameVersion or run.gameVersion == "") and run.serverBuild then
		run.gameVersion = run.serverBuild;
	end
	if not run.gameVersion or run.gameVersion == "" then
		run.gameVersion = "unknown";
	end
end

local function InitDB()
	local raw = ASR_RunRecorderDB;
	if type(raw) ~= "table" then
		raw = {};
	end
	if type(raw.runs) ~= "table" then
		raw.runs = {};
	end
	raw.schema = SCHEMA;
	-- Always stamp the running version (1.0.1 kept "1.0.0" from an older file).
	raw.version = VERSION;
	if raw.consented == nil then
		-- 1.2.0: first-load opt-in. Older saves that defaulted to on must confirm once.
		raw.consented = false;
		raw.enabled = false;
	end
	if not raw.consented then
		raw.enabled = false;
	elseif raw.enabled == nil then
		raw.enabled = true;
	end
	if raw.names == nil then
		raw.names = false;
	end
	if not raw.salt or raw.salt == "" then
		-- Temporary db pointer so AnonId/NewSalt can write the salt.
		db = raw;
		raw.salt = NewSalt();
	end
	local interval = tonumber(raw.interval) or DEFAULT_INTERVAL;
	if interval < MIN_INTERVAL then
		interval = MIN_INTERVAL;
	elseif interval > MAX_INTERVAL then
		interval = MAX_INTERVAL;
	end
	raw.interval = interval;
	ASR_RunRecorderDB = raw;
	db = raw;
	if not raw.names then
		AnonymizeStoredRuns();
	end
	for i = 1, getn(raw.runs) do
		FillRunVersions(raw.runs[i]);
	end
end

local function TrimRuns()
	while getn(db.runs) > MAX_RUNS do
		table.remove(db.runs, 1);
	end
end

-- ─── Snapshot builders ───────────────────────────────────────────────────────
-- Every field is read from a live global (or a documented getter) under pcall.
-- If the API has not sent a line yet, the table is empty rather than an error.

local function CopyKeys(src, keys)
	local out = {};
	if type(src) ~= "table" then
		return out;
	end
	for i = 1, getn(keys) do
		local k = keys[i];
		local v = src[k];
		local typ = type(v);
		if typ == "number" or typ == "string" or typ == "boolean" then
			out[k] = v;
		end
	end
	return out;
end

local function RunTime()
	local t = SafeCall(AZS_GetRunTime);
	if t then
		return t;
	end
	if type(AZS_RUN) == "table" then
		return tonumber(AZS_RUN.t);
	end
	return nil;
end

local function RunId()
	local id = SafeCall(AZS_API_RunId);
	if id then
		return id;
	end
	if type(AZS_ZONE) == "table" and AZS_ZONE.run then
		return tostring(AZS_ZONE.run);
	end
	return nil;
end

local function IsHub()
	return type(AZS_ZONE) == "table" and Num(AZS_ZONE.hub) == 1;
end

local function InRunWorld()
	return type(AZS_ZONE) == "table" and AZS_ZONE.zone and not IsHub();
end

-- Set bonuses from the worn armor (AZS_ARMOR.set) and the same rules
-- the character sheet uses (AZS_GEN.setRules / setBonuses).
-- If those tables are missing, only the piece counts are stored.
local function DetectSets()
	local armor = AZS_ARMOR;
	if type(armor) ~= "table" then
		return {};
	end
	local sets, by = {}, {};
	for i = 1, getn(armor) do
		local a = armor[i];
		if type(a) == "table" and a.set and a.set ~= "" then
			local rarity = tonumber(a.rarity) or 0;
			local key = rarity .. ":" .. tostring(a.set);
			local s = by[key];
			if not s then
				s = { rarity = rarity, name = a.set, n = 0, pieces = {}, bonuses = {} };
				by[key] = s;
				table.insert(sets, s);
			end
			s.n = s.n + 1;
			table.insert(s.pieces, {
				slot = a.slot,
				stars = tonumber(a.stars) or 0,
				name = a.name,
			});
		end
	end
	local gen = _G.AZS_GEN;
	local rules = gen and gen.setRules;
	local bonuses = gen and gen.setBonuses;
	local classKey = type(AZS_ZONE) == "table" and AZS_ZONE.class or "";
	if type(rules) == "table" and type(rules.pieces) == "table" and type(bonuses) == "table" then
		local last = getn(rules.pieces);
		for _, s in ipairs(sets) do
			local function at(stars)
				local n = 0;
				for _, p in ipairs(s.pieces) do
					if (p.stars or 0) >= stars then
						n = n + 1;
					end
				end
				return n;
			end
			s.of = rules.pieces[last];
			s.bonuses = {};
			for i, need in ipairs(rules.pieces) do
				local bonus;
				for _, b in ipairs(bonuses) do
					if b.rarity == s.rarity and b.pieces == need and (b.class == "" or b.class == classKey) then
						bonus = b;
						if b.class == classKey then
							break;
						end
					end
				end
				if bonus then
					local starNeed = rules.stars and rules.stars[i] or 0;
					local have = at(starNeed);
					local awake = have >= need;
					local empowerStars = rules.empowerStars or 0;
					local empowered = awake and i == last and at(empowerStars) >= need;
					local vIndex = (empowered or (bonus.follows and awake and at(empowerStars) >= (rules.pieces[last] or need))) and 2 or 1;
					local vars = {
						v = bonus.v and bonus.v[vIndex],
						v2 = bonus.v2 and bonus.v2[vIndex],
						v3 = bonus.v3 and bonus.v3[vIndex],
					};
					table.insert(s.bonuses, {
						pieces = need,
						stars = starNeed,
						have = math.min(have, need),
						awake = awake and true or false,
						empowered = empowered and true or false,
						text = Fill(bonus.text, vars),
					});
				end
			end
		end
	end
	table.sort(sets, function(a, b)
		if a.n ~= b.n then
			return a.n > b.n;
		end
		return (a.rarity or 0) > (b.rarity or 0);
	end);
	return sets;
end

local function TalentBuild()
	-- The hero-menu talent string the client sends on world entry
	-- (CVar azsTalents<CLASS>). May be empty.
	local class = type(AZS_ZONE) == "table" and AZS_ZONE.class;
	if (not class or class == "") and UnitClass then
		local _, token = UnitClass("player");
		class = token and string.lower(token) or nil;
	end
	if not class or not GetCVar then
		return nil, class;
	end
	-- The CVar uses the unit token in uppercase (azsTalentsSHAMAN).
	local token = string.upper(class);
	local ok, value = pcall(GetCVar, "azsTalents" .. token);
	if ok and value and value ~= "" then
		return value, class;
	end
	return nil, class;
end

local function CharacterInfo()
	local name = SafeCall(UnitName, "player");
	local realm = SafeCall(GetRealmName);
	local cname, ctoken = SafeCall(UnitClass, "player");
	local rname, rtoken = SafeCall(UnitRace, "player");
	local sex = SafeCall(UnitSex, "player");
	local zone = type(AZS_ZONE) == "table" and AZS_ZONE or {};
	local info = {
		class = zone.class or (ctoken and string.lower(ctoken)) or ctoken,
		className = zone.cname or cname,
		race = zone.race or (rtoken and string.lower(rtoken)) or rtoken,
		raceName = zone.rname or rname,
		gender = zone.gender or sex,
		hero = zone.hero,
	};
	if db and db.names then
		info.name = name;
		info.realm = realm;
	else
		info.name = AnonId(name, realm);
	end
	return info;
end

local function PlayerPos()
	local pos = SafeCall(AZS_GetPlayerPosition);
	if type(pos) == "table" and pos.x and pos.y then
		return pos.x, pos.y;
	end
	if type(AZS_RUN) == "table" then
		return tonumber(AZS_RUN.px), tonumber(AZS_RUN.py);
	end
	return nil, nil;
end

-- A full point-in-time picture of the hero. Used as the start snapshot and as
-- the base for later diffs.
local function BuildSnapshot()
	local r = type(AZS_RUN) == "table" and AZS_RUN or {};
	local snap = {
		t = RunTime() or Num(r.t),
		run = CopyKeys(r, RUN_KEYS),
		stats = CopyPlain(AZS_STATS) or {},
		runstats = CopyPlain(AZS_RUNSTATS) or {},
		caps = CopyPlain(AZS_CAPS) or CopyPlain(SafeCall(AZS_GetStatCaps)) or {},
		spells = CopyRows(AZS_SPELLS, SPELL_FIELDS),
		abilities = CopyRows(AZS_ABILITIES, ABILITY_FIELDS),
		gear = CopyRows(AZS_GEAR, GEAR_FIELDS),
		armor = CopyRows(AZS_ARMOR, ARMOR_FIELDS),
		sets = DetectSets(),
		powers = CopyRows(AZS_POWERS, POWER_FIELDS),
		meter = CopyRows(AZS_METER, METER_FIELDS),
		healing = CopyRows(AZS_HEALING, METER_FIELDS),
		bossmeter = CopyRows(AZS_BOSSMETER, METER_FIELDS),
		taken = CopyRows(AZS_TAKEN, TAKEN_FIELDS),
	};
	-- Prefer the getter copies when the globals are empty (API not yet stamped).
	if getn(snap.meter) == 0 then
		local m = SafeCall(AZS_GetMeter);
		if type(m) == "table" then
			snap.meter = CopyRows(m, METER_FIELDS);
		end
	end
	if getn(snap.healing) == 0 then
		local h = SafeCall(AZS_GetHealing);
		if type(h) == "table" then
			snap.healing = CopyRows(h, METER_FIELDS);
		end
	end
	if getn(snap.bossmeter) == 0 then
		local b = SafeCall(AZS_GetBossMeter);
		if type(b) == "table" then
			snap.bossmeter = CopyRows(b, METER_FIELDS);
		end
	end
	return snap;
end

-- Only the fields that changed since the last full snapshot, plus t and reason.
-- Nested lists are stored in full when any row changed (they are small).
-- 1.0.1: spell/ability rows compared on everything except the live `cd`
-- countdown, which changes on every 1-second AZSSPELLS line.
local function SameRows(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return DeepEqual(a, b);
	end
	if getn(a) ~= getn(b) then
		return false;
	end
	for i = 1, getn(a) do
		local x, y = a[i], b[i];
		if type(x) ~= "table" or type(y) ~= "table" then
			if not DeepEqual(x, y) then
				return false;
			end
		else
			for k, v in pairs(x) do
				if k ~= "cd" and not DeepEqual(v, y[k]) then
					return false;
				end
			end
			for k in pairs(y) do
				if k ~= "cd" and x[k] == nil then
					return false;
				end
			end
		end
	end
	return true;
end

-- Event snapshots that only exist to catch a rank/gear/ability change. If that
-- section did not change, nothing is stored (the next tick carries the rest).
local CHANGE_ONLY = { spells = "spells", gear = "gear", armor = "armor", abilities = "abilities" };

local function DiffSnapshot(full, reason)
	local diff = { t = full.t, reason = reason };
	if not lastSnap then
		for k, v in pairs(full) do
			diff[k] = v;
		end
		return diff, false;
	end
	local changed = false;
	local function put(key, equalFn)
		if not equalFn(full[key], lastSnap[key]) then
			diff[key] = full[key];
			changed = true;
		end
	end
	put("run", DeepEqual);
	put("stats", DeepEqual);
	put("runstats", DeepEqual);
	put("caps", DeepEqual);
	put("spells", SameRows);
	put("abilities", SameRows);
	put("gear", DeepEqual);
	put("armor", DeepEqual);
	put("sets", DeepEqual);
	put("powers", DeepEqual);
	put("meter", DeepEqual);
	put("healing", DeepEqual);
	put("bossmeter", DeepEqual);
	put("taken", DeepEqual);
	return diff, not changed;
end

-- ─── Run lifecycle ───────────────────────────────────────────────────────────

local function EnableUpdates(on)
	if not frame then
		return;
	end
	if on then
		frame:SetScript("OnUpdate", frame.OnUpdate);
	else
		frame:SetScript("OnUpdate", nil);
	end
end

local function TrimTicks(run)
	local snaps = run.snapshots;
	if getn(snaps) <= MAX_TICKS then
		return;
	end
	-- Drop the oldest periodic ticks; keep event snapshots (level, boss, end, mark).
	local kept, ticks = {}, 0;
	-- Count ticks from the end so we keep the most recent ones.
	local tickIdx = {};
	for i = 1, getn(snaps) do
		if snaps[i].reason == "tick" then
			table.insert(tickIdx, i);
		end
	end
	local drop = getn(tickIdx) - MAX_TICKS;
	if drop <= 0 then
		return;
	end
	local dropSet = {};
	for i = 1, drop do
		dropSet[tickIdx[i]] = true;
	end
	for i = 1, getn(snaps) do
		if not dropSet[i] then
			table.insert(kept, snaps[i]);
		else
			ticks = ticks + 1;
		end
	end
	run.snapshots = kept;
	run.ticksDropped = (run.ticksDropped or 0) + ticks;
	run.truncated = true;
end

local function PushEvent(kind, extra)
	if not current then
		return;
	end
	local ev = extra or {};
	ev.t = RunTime() or ev.t;
	ev.kind = kind;
	if getn(current.events) >= MAX_EVENTS then
		table.remove(current.events, 1);
		current.eventsDropped = (current.eventsDropped or 0) + 1;
		current.truncated = true;
	end
	table.insert(current.events, ev);
end

local function AddSnapshot(reason)
	if not current then
		return;
	end
	local full = BuildSnapshot();
	local only = CHANGE_ONLY[reason];
	if only and lastSnap then
		local same = (only == "spells" or only == "abilities") and SameRows(full[only], lastSnap[only])
			or DeepEqual(full[only], lastSnap[only]);
		if same then
			return; -- 1.0.1: the line repeated without a real change
		end
	end
	local diff, empty = DiffSnapshot(full, reason);
	if empty and reason == "tick" then
		return;
	end
	table.insert(current.snapshots, diff);
	current.snapshotCount = (current.snapshotCount or 0) + 1;
	lastSnap = full;
	TrimTicks(current);
end

local function RequestAbilities()
	-- AZS_ABILITIES is only filled after an explicit request, and it clears on
	-- every AZSZONE (including /reload). Safe no-op if the API is missing.
	SafeCall(AZS_RequestAbilities);
end

local function GameVersion()
	-- Prefer the server's advertised build (the patch the run actually played on).
	local ver = AZS and AZS.ServerBuild;
	if (not ver or ver == "") and GetAddOnMetadata then
		ver = SafeCall(GetAddOnMetadata, "AzerothSurvivors", "Version");
	end
	if not ver or ver == "" then
		return "unknown";
	end
	return tostring(ver);
end

local function StampVersions(rec)
	if type(rec) ~= "table" then
		return;
	end
	rec.addon = VERSION;
	if AZS and AZS.ServerBuild then
		rec.serverBuild = AZS.ServerBuild;
	end
	if AZS and AZS.ServerProto then
		rec.serverProto = AZS.ServerProto;
	end
	rec.gameVersion = GameVersion();
	if rec.serverBuild and (not rec.gameVersion or rec.gameVersion == "unknown") then
		rec.gameVersion = rec.serverBuild;
	end
	if not rec.gameVersion or rec.gameVersion == "" then
		rec.gameVersion = "unknown";
	end
end

local function HideSaveReminder()
	if reminderFrame then
		pcall(function()
			reminderFrame:Hide();
		end);
	end
end

local function ShowSaveReminder(kind)
	-- SavedVariables are only written on /reload, logout, or a clean exit.
	-- This is a reminder, not a flush — the client has no mid-session write API.
	local n = (db and db.runs and getn(db.runs)) or 0;
	local msg = string.format(
		"Run recorded (%s stored). Type |cffffffff/reload|r or log out so it is written to disk, then send WTF\\Account\\<ACCOUNT>\\SavedVariables\\ASR_RunRecorder.lua. You can play more runs first — they all save together. Do not force-close the game before that.",
		tostring(n));
	if kind == "short" then
		msg = "Previous runs are still only in memory. Type |cffffffff/reload|r or log out to write them to disk.";
	end
	Chat(msg);
	if not CreateFrame or not UIParent then
		return;
	end
	if not reminderFrame then
		local ok, f = pcall(CreateFrame, "Button", "ASR_RunRecorderReminder", UIParent);
		if not ok or not f then
			return;
		end
		pcall(function()
			f:SetWidth(560);
			f:SetHeight(72);
			f:SetPoint("TOP", UIParent, "TOP", 0, -40);
			if f.SetFrameStrata then
				f:SetFrameStrata("DIALOG");
			end
			if f.SetBackdrop then
				f:SetBackdrop({
					bgFile = "Interface\\Buttons\\WHITE8X8",
					edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
					edgeSize = 12,
					insets = { left = 3, right = 3, top = 3, bottom = 3 },
				});
				f:SetBackdropColor(0.05, 0.07, 0.1, 0.92);
				f:SetBackdropBorderColor(0.5, 0.78, 0.89, 1);
			end
			if f.EnableMouse then
				f:EnableMouse(true);
			end
			local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
			if fs then
				fs:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -10);
				fs:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 10);
				if fs.SetJustifyH then
					fs:SetJustifyH("LEFT");
				end
				if fs.SetJustifyV then
					fs:SetJustifyV("MIDDLE");
				end
				f.text = fs;
			end
			f:SetScript("OnClick", function()
				HideSaveReminder();
			end);
		end);
		reminderFrame = f;
	end
	if reminderFrame and reminderFrame.text and reminderFrame.text.SetText then
		pcall(reminderFrame.text.SetText, reminderFrame.text,
			"ASR Run Recorder: type /reload or log out to save your log. Click to dismiss.");
	end
	if reminderFrame and reminderFrame.Show then
		pcall(function()
			reminderFrame:Show();
		end);
	end
end

local function MarkDirty()
	dirty = true;
	if db then
		db.dirty = true;
	end
end

local function ClearDirty()
	dirty = false;
	if db then
		db.dirty = false;
	end
end

local function IsCardHand(src)
	return type(src) == "table" and (src.kind == "spell" or src.kind == "jewel");
end

local function CopyHand(src)
	src = src or AZS_CARDS;
	if not IsCardHand(src) then
		return nil;
	end
	local hand = CopyKeys(src, HAND_KEYS);
	hand.kind = src.kind;
	if src.kind == "jewel" then
		hand.cards = CopyRows(src.cards, JEWEL_CARD_FIELDS);
	else
		hand.cards = CopyRows(src.cards, SPELL_CARD_FIELDS);
		for i = 1, getn(hand.cards) do
			local c = hand.cards[i];
			if type(c) == "table" and (not c.name or c.name == "") and c.spell then
				local n = SafeCall(AZS_SpellName, c.spell);
				if not n and GetSpellInfo then
					n = SafeCall(GetSpellInfo, c.spell);
				end
				if n and n ~= "" then
					c.name = n;
				end
			end
		end
	end
	if type(src.tips) == "table" then
		for i = 1, getn(hand.cards) do
			local tip = src.tips[i];
			if type(tip) == "string" and tip ~= "" and hand.cards[i] then
				hand.cards[i].tip = tip;
			end
		end
	end
	return hand;
end

local function PushCard(action, extra)
	if not current then
		return;
	end
	current.cards = current.cards or {};
	local row = extra or {};
	row.t = RunTime() or row.t;
	row.action = action;
	if getn(current.cards) >= MAX_CARDS_LOG then
		table.remove(current.cards, 1);
		current.cardsDropped = (current.cardsDropped or 0) + 1;
		current.truncated = true;
	end
	table.insert(current.cards, row);
	MarkDirty();
end

local function NoteCardOffer()
	if not current then
		return;
	end
	local hand = CopyHand();
	if not hand then
		lastOffer = nil;
		return;
	end
	lastOfferN = lastOfferN + 1;
	hand.n = lastOfferN;
	lastOffer = hand;
	PushCard("offer", {
		n = lastOfferN,
		kind = hand.kind,
		src = hand.src,
		lvl = hand.lvl,
		sl = hand.sl,
		slm = hand.slm,
		rr = hand.rr,
		rc = hand.rc,
		bn = hand.bn,
		sk = hand.sk,
		cards = hand.cards,
	});
	PushEvent("cards_offer", { n = lastOfferN, kind = hand.kind, src = hand.src, lvl = hand.lvl, count = getn(hand.cards) });
end

local function NoteCardTip(index, text)
	if not current or not lastOffer or not text or text == "" then
		return;
	end
	index = tonumber(index);
	if not index or not lastOffer.cards or not lastOffer.cards[index] then
		return;
	end
	lastOffer.cards[index].tip = text;
	-- Update the stored offer row if it is still the last one.
	local list = current.cards;
	if list then
		for i = getn(list), 1, -1 do
			if list[i].action == "offer" and list[i].n == lastOffer.n then
				if list[i].cards and list[i].cards[index] then
					list[i].cards[index].tip = text;
				end
				break;
			end
		end
	end
end

local function NoteCardCommand(command)
	if not current or type(command) ~= "string" then
		return;
	end
	local action, arg = string.match(command, "^(%S+)%s*(.*)$");
	if action ~= "pick" and action ~= "reroll" and action ~= "skip" and action ~= "banish" and action ~= "close" then
		return;
	end
	local index = tonumber(arg);
	local offer = lastOffer or CopyHand();
	local row = {
		n = offer and offer.n or lastOfferN,
		kind = offer and offer.kind,
		src = offer and offer.src,
		lvl = offer and offer.lvl,
		index = index,
		offered = offer and offer.cards or nil,
	};
	if (action == "pick" or action == "banish") and offer and offer.cards and index then
		row.card = offer.cards[index];
	end
	PushCard(action, row);
	PushEvent("cards_" .. action, {
		n = row.n,
		kind = row.kind,
		src = row.src,
		lvl = row.lvl,
		index = index,
		key = row.card and (row.card.key or row.card.name) or nil,
	});
end

local function HookAddonMessages()
	-- Observe-only. Cards.lua keeps a local copy of AZS.SendCommand, so we
	-- watch the underlying SendAddonMessage used by that command.
	local function watch(prefix, message)
		if prefix == "AZSCMD" then
			NoteCardCommand(message);
		end
	end
	if hooksecurefunc then
		pcall(hooksecurefunc, "SendAddonMessage", watch);
		return;
	end
	if type(SendAddonMessage) == "function" then
		local orig = SendAddonMessage;
		SendAddonMessage = function(prefix, message, channel, target)
			watch(prefix, message);
			return orig(prefix, message, channel, target);
		end;
	end
end

local function StartRun(reason)
	if not db or not db.enabled then
		return;
	end
	if current then
		return;
	end
	if not InRunWorld() then
		return;
	end
	-- 1.0.1: a run that already ended (death / victory screen, the AZSRUN lines
	-- that keep coming after AZSEND) must not open a second, empty record.
	local rid = RunId();
	if rid and rid == lastEndedId then
		return;
	end
	if rid and db.runs then
		for i = getn(db.runs), 1, -1 do
			local old = db.runs[i];
			if old and old.id == rid and old.ended then
				lastEndedId = rid;
				return;
			end
		end
	end
	if dirty then
		ShowSaveReminder("short");
	end
	pending = false;
	awaitingRunLine = false;
	startPos = nil;
	tickAcc = 0;
	lastOffer = nil;
	lastOfferN = 0;
	local zone = CopyKeys(AZS_ZONE, ZONE_KEYS);
	local talents, classKey = TalentBuild();
	local rec = {
		schema = SCHEMA,
		addon = VERSION,
		id = RunId(),
		startedAt = date and date("%Y-%m-%d %H:%M:%S") or nil,
		startReason = reason,
		serverBuild = AZS and AZS.ServerBuild or nil,
		serverProto = AZS and AZS.ServerProto or nil,
		gameVersion = GameVersion(),
		character = CharacterInfo(),
		zone = zone,
		talents = talents,
		talentClass = classKey,
		names = db.names and true or false,
		start = BuildSnapshot(),
		snapshots = {},
		events = {},
		cards = {},
		snapshotCount = 0,
		truncated = false,
	};
	current = rec;
	StampVersions(current);
	lastSnap = rec.start;
	lastLvl = Num(rec.start.run and rec.start.run.lvl);
	lastBosses = Num(rec.start.run and (rec.start.run.bo or rec.start.run.bk));
	lastSched = {};
	if type(AZS_SCHEDULE) == "table" then
		for i = 1, getn(AZS_SCHEDULE) do
			local b = AZS_SCHEDULE[i];
			if type(b) == "table" then
				lastSched[Num(b.index)] = b.state;
			end
		end
	end
	table.insert(db.runs, rec);
	TrimRuns();
	MarkDirty();
	RequestAbilities();
	EnableUpdates(true);
	local z = zone.zname or zone.zone or "?";
	local diff = zone.diff or "";
	local heroic = Num(zone.heroic);
	local tag = diff;
	if heroic > 0 then
		tag = (tag ~= "" and (tag .. " ") or "") .. "Heroic " .. heroic;
	end
	Chat(string.format("Recording started (%s) — %s %s. /asrrec status", reason, z, tag));
end

local function EndRun(reason, result)
	if not current then
		pending = false;
		EnableUpdates(false);
		return;
	end
	AddSnapshot("end");
	local summary = SafeCall(AZS_GetRunSummary);
	if type(summary) ~= "table" then
		summary = CopyPlain(AZS_END);
	end
	current.ended = {
		reason = reason,
		result = result or (type(summary) == "table" and summary.result) or (type(AZS_RUN) == "table" and AZS_RUN.ph) or reason,
		at = date and date("%Y-%m-%d %H:%M:%S") or nil,
		t = RunTime(),
		summary = summary or {},
	};
	PushEvent("end", { result = current.ended.result, reason = reason });
	StampVersions(current);
	lastEndedId = current.id;
	MarkDirty();
	local nCards = current.cards and getn(current.cards) or 0;
	Chat(string.format("Recording stopped (%s, %s). %d snapshots, %d events, %d card choices.",
		tostring(current.ended.result), reason, current.snapshotCount or 0, getn(current.events), nCards));
	current = nil;
	lastSnap = nil;
	lastOffer = nil;
	pending = false;
	awaitingRunLine = false;
	startPos = nil;
	EnableUpdates(false);
	ShowSaveReminder();
end

local function ArmPending()
	if not db or not db.enabled or current or not InRunWorld() then
		return;
	end
	pending = true;
	startPos = nil;
	local x, y = PlayerPos();
	if x and y then
		startPos = { x = x, y = y };
	end
	tickAcc = 0;
	EnableUpdates(true);
end

-- Called on every AZSRUN line and from OnUpdate.
local function ConsiderStart()
	if current or not db or not db.enabled or not InRunWorld() then
		return;
	end
	-- A leftover AZS_RUN from the previous world (or a hub) must not start a
	-- recording; wait for the AZSRUN line that follows this AZSZONE.
	if awaitingRunLine then
		return;
	end
	local r = AZS_RUN or {};
	local ph = r.ph;
	local t = Num(r.t);
	if ph == "dead" or ph == "victory" then
		return; -- 1.0.1: never start on a finished run
	end
	if ph == "playing" or ph == "choosing" or ph == "paused" then
		local reason = (t >= 2 and "reload") or "playing";
		StartRun(reason);
		return;
	end
	if t > 0 and ph and ph ~= "ready" then
		StartRun("run");
		return;
	end
	-- First movement while the run is still in "ready".
	local x, y = PlayerPos();
	if x and y then
		if not startPos then
			startPos = { x = x, y = y };
		elseif math.abs(x - startPos.x) > 0.25 or math.abs(y - startPos.y) > 0.25 then
			StartRun("movement");
		end
	end
end

local function ScheduleKills()
	if type(AZS_SCHEDULE) ~= "table" then
		return;
	end
	for i = 1, getn(AZS_SCHEDULE) do
		local b = AZS_SCHEDULE[i];
		if type(b) == "table" then
			local idx = Num(b.index);
			local prev = lastSched[idx];
			if b.state == "dead" and prev and prev ~= "dead" then
				PushEvent("boss", {
					name = b.name,
					index = idx,
					at = b.at,
					final = b.final,
				});
				AddSnapshot("boss");
				RequestAbilities();
			end
			lastSched[idx] = b.state;
		end
	end
end

local function OnRunLine()
	if not db or not db.enabled then
		return;
	end
	if not current then
		if pending or InRunWorld() then
			ConsiderStart();
		end
		return;
	end
	-- A new run id mid-record: close the old one and start again.
	local id = RunId();
	if id and current.id and id ~= current.id then
		EndRun("new_run", "left");
		ArmPending();
		ConsiderStart();
		return;
	end
	local r = AZS_RUN or {};
	local lvl = Num(r.lvl);
	if lvl > lastLvl then
		PushEvent("level", { lvl = lvl, from = lastLvl, sl = Num(r.sl) });
		AddSnapshot("level");
		RequestAbilities();
		lastLvl = lvl;
	end
	local bosses = Num(r.bo or r.bk);
	if bosses > lastBosses then
		-- ScheduleKills usually fires first and already logged the name.
		-- If the schedule line never came, still record the tally change.
		local already = false;
		local evs = current.events;
		if evs and getn(evs) > 0 and evs[getn(evs)].kind == "boss" then
			already = true;
		end
		if not already then
			PushEvent("boss", { slain = bosses, from = lastBosses });
			AddSnapshot("boss");
		end
		lastBosses = bosses;
	else
		lastBosses = bosses;
	end
	local ph = r.ph;
	if ph == "victory" or ph == "dead" then
		-- AZSEND usually follows; if it doesn't, close on the phase change.
		if not current.ending then
			current.ending = ph;
			current.endingSince = GetTime();
			PushEvent("phase", { ph = ph });
		end
	end
end

-- ─── Frame: events and a cheap OnUpdate ──────────────────────────────────────

frame = CreateFrame("Frame", "ASR_RunRecorderFrame");

function frame.OnUpdate(self, elapsed)
	-- Explicit arguments (self, elapsed). Never read the 1.12 arg1 global.
	if not db or not db.enabled then
		return;
	end
	tickAcc = tickAcc + (elapsed or 0);
	if pending and not current then
		if tickAcc >= 0.25 then
			tickAcc = 0;
			ConsiderStart();
		end
		return;
	end
	if not current then
		EnableUpdates(false);
		return;
	end
	-- Close a run whose end phase was seen, once AZS_END (or a short grace) is in.
	if current.ending then
		if type(AZS_END) == "table" and AZS_END.result then
			EndRun("phase", current.ending);
			return;
		end
		if current.endingSince and (GetTime() - current.endingSince) >= 3 then
			EndRun("phase", current.ending);
			return;
		end
	end
	local interval = db.interval or DEFAULT_INTERVAL;
	if tickAcc >= interval then
		tickAcc = 0;
		local ph = type(AZS_RUN) == "table" and AZS_RUN.ph;
		if ph == "playing" or ph == "choosing" or ph == "paused" then
			AddSnapshot("tick");
		end
	end
end

frame:SetScript("OnEvent", function(self, event, addonName)
	if event == "ADDON_LOADED" then
		if addonName == ADDON then
			InitDB();
		end
		return;
	end
	if event == "PLAYER_LOGOUT" then
		-- The client writes SavedVariables after this event returns.
		ClearDirty();
		return;
	end
	if event == "PLAYER_ENTERING_WORLD" then
		if not db then
			InitDB();
		end
		if db and not db.consented then
			ShowOptInNotice();
		end
		-- AzerothSurvivors already sends `sync` on this event. We do not send a
		-- second one; our AZS.On handlers will hear the same replies.
		return;
	end
end);

frame:RegisterEvent("ADDON_LOADED");
frame:RegisterEvent("PLAYER_LOGOUT");
frame:RegisterEvent("PLAYER_ENTERING_WORLD");

-- ─── AZS lines (registered at load; AzerothSurvivors is already present) ─────

local function Hook(prefix, fn)
	if not (AZS and AZS.On) then
		return;
	end
	AZS.On(prefix, fn);
end

Hook("AZSZONE", function()
	if not db then
		InitDB();
	end
	if current then
		local id = RunId();
		if IsHub() or (id and current.id and id ~= current.id) then
			EndRun(IsHub() and "hub" or "new_zone", current.ending or "left");
		end
	end
	if InRunWorld() then
		ArmPending();
		-- Do not ConsiderStart here: AZS_RUN may still describe the last world.
		awaitingRunLine = true;
	else
		pending = false;
		awaitingRunLine = false;
		if not current then
			EnableUpdates(false);
		end
	end
end);

Hook("AZSRUN", function()
	awaitingRunLine = false;
	OnRunLine();
end);

Hook("AZSBOSSES", function()
	if current then
		ScheduleKills();
	end
end);

Hook("AZSEND", function()
	if current then
		local result = type(AZS_END) == "table" and AZS_END.result or nil;
		EndRun("azsend", result);
	end
end);

Hook("AZSSPELLS", function()
	if current then
		-- A new rank from a level-up card. Cheap: only store if ranks changed.
		AddSnapshot("spells");
	end
end);

Hook("AZSGEAR", function()
	if current then
		AddSnapshot("gear");
	end
end);

Hook("AZSARMOR", function()
	if current then
		AddSnapshot("armor");
	end
end);

Hook("AZSABILITIES", function()
	if current then
		AddSnapshot("abilities");
	end
end);

Hook("AZSCARDS", function()
	if current then
		NoteCardOffer();
	end
end);

Hook("AZSCARDTIP", function(msg)
	if not current then
		return;
	end
	local i, text;
	if type(msg) == "string" then
		i = tonumber(string.match(msg, "^i=(%d+)"));
		text = string.match(msg, ";text=(.*)$");
	end
	if not i and type(AZS_CARDS) == "table" and type(AZS_CARDS.tips) == "table" then
		-- Fall back to the latest tip already stamped on AZS_CARDS.
		for n, tip in pairs(AZS_CARDS.tips) do
			NoteCardTip(n, tip);
		end
		return;
	end
	NoteCardTip(i, text);
end);

-- ─── Opt-in notice and export ────────────────────────────────────────────────

local CONSENT_CHAT = "ASR Run Recorder is voluntary. If you opt in, it records your runs for balance review: class and build, difficulty, outcome, level over time, damage meters, gear and sets, and which cards were offered and picked. Character names are hashed unless you type /asrrec names on. Nothing is sent automatically — you choose whether to share the saved file. The game only writes that file when you /reload or log out. Turn it off any time with /asrrec off.";

local optInFrame;

function HideOptIn()
	if optInFrame then
		pcall(function()
			optInFrame:Hide();
		end);
	end
end

function ConsentAndEnable()
	if not db then
		InitDB();
	end
	db.consented = true;
	db.enabled = true;
	HideOptIn();
	Chat("Thanks — recording is on. Type /asrrec off any time to stop. After a run, /reload or log out to save, then /asrrec export if you want a shareable file with only run data.");
	if InRunWorld() and not current then
		ArmPending();
		ConsiderStart();
	end
end

function ShowOptInNotice()
	if not db or db.consented then
		return;
	end
	Chat(CONSENT_CHAT);
	Chat("Type |cffffffff/asrrec on|r to start recording, or |cffffffff/asrrec off|r to decline for now.");
	if not CreateFrame or not UIParent then
		return;
	end
	if not optInFrame then
		local ok, f = pcall(CreateFrame, "Frame", "ASR_RunRecorderOptIn", UIParent);
		if not ok or not f then
			return;
		end
		pcall(function()
			f:SetWidth(540);
			f:SetHeight(200);
			f:SetPoint("TOP", UIParent, "TOP", 0, -80);
			if f.SetFrameStrata then
				f:SetFrameStrata("DIALOG");
			end
			if f.SetBackdrop then
				f:SetBackdrop({
					bgFile = "Interface\\Buttons\\WHITE8X8",
					edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
					edgeSize = 12,
					insets = { left = 3, right = 3, top = 3, bottom = 3 },
				});
				f:SetBackdropColor(0.05, 0.07, 0.1, 0.94);
				f:SetBackdropBorderColor(0.5, 0.78, 0.89, 1);
			end
			local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
			if fs then
				fs:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14);
				fs:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -14);
				if fs.SetJustifyH then
					fs:SetJustifyH("LEFT");
				end
				fs:SetText("ASR Run Recorder is voluntary. If you opt in, it records class and build, difficulty, outcome, level over time, damage meters, gear and sets, and cards offered vs picked. Names are hashed unless you use /asrrec names on. Nothing is sent automatically. The file is only written on /reload or logout. You can type /asrrec off at any time.");
			end
			local function MakeBtn(name, text, x, click)
				local b = CreateFrame("Button", name, f, "UIPanelButtonTemplate");
				if not b then
					b = CreateFrame("Button", name, f);
				end
				b:SetWidth(180);
				b:SetHeight(24);
				b:SetPoint("BOTTOM", f, "BOTTOM", x, 16);
				if b.SetText then
					b:SetText(text);
				end
				b:SetScript("OnClick", click);
				return b;
			end
			MakeBtn("ASR_RunRecorderOptInYes", "Start recording", -100, function()
				ConsentAndEnable();
			end);
			MakeBtn("ASR_RunRecorderOptInNo", "Not now", 100, function()
				HideOptIn();
				Chat("No problem. Type /asrrec on later if you want to help.");
			end);
		end);
		optInFrame = f;
	end
	if optInFrame and optInFrame.Show then
		pcall(function()
			optInFrame:Show();
		end);
	end
end

local function DeepCopy(v)
	if type(v) ~= "table" then
		return v;
	end
	local out = {};
	for k, val in pairs(v) do
		out[k] = DeepCopy(val);
	end
	return out;
end

local function PrepareExport(onlyLast)
	if not db then
		InitDB();
	end
	local src = db.runs or {};
	local outRuns = {};
	if onlyLast and getn(src) > 0 then
		local rec = DeepCopy(src[getn(src)]);
		FillRunVersions(rec);
		table.insert(outRuns, rec);
	else
		for i = 1, getn(src) do
			local rec = DeepCopy(src[i]);
			FillRunVersions(rec);
			table.insert(outRuns, rec);
		end
	end
	-- Only run records. No settings, consent flag, or name-salt.
	ASR_RunRecorderExport = {
		format = "asr-run-export",
		formatVersion = 1,
		addon = VERSION,
		schema = SCHEMA,
		exportedAt = date and date("%Y-%m-%d %H:%M:%S") or nil,
		runs = outRuns,
	};
	MarkDirty();
	return getn(outRuns);
end

local function ShowExportFrame(n)
	local path = "WTF\\Account\\<ACCOUNT>\\SavedVariables\\ASR_RunRecorderExport.lua";
	local lines = {
		string.format("ASR Run Recorder export: %d run(s). Format asr-run-export v1, add-on %s.", n, VERSION),
		"Type /reload or log out, then send this file:",
		path,
		"This file has only run data — no settings and no name-salt.",
	};
	if db and db.runs then
		local src = (ASR_RunRecorderExport and ASR_RunRecorderExport.runs) or db.runs;
		local max = math.min(8, getn(src));
		for i = 1, max do
			local r = src[i];
			local z = r.zone or {};
			local ended = r.ended or {};
			table.insert(lines, string.format("  %s  %s  %s  %s  game %s  addon %s",
				tostring(r.id or "?"),
				tostring((r.character and (r.character.className or r.character.class)) or z.class or "?"),
				tostring(z.diff or ""),
				tostring(ended.result or (r.start and r.start.run and r.start.run.ph) or "?"),
				tostring(r.gameVersion or r.serverBuild or "unknown"),
				tostring(r.addon or VERSION)));
		end
		if getn(src) > max then
			table.insert(lines, string.format("  … and %d more.", getn(src) - max));
		end
	end
	local text = table.concat(lines, "\n");
	for i = 1, getn(lines) do
		Chat(lines[i]);
	end
	if not CreateFrame or not UIParent then
		return;
	end
	local ok, f = pcall(CreateFrame, "Frame", "ASR_RunRecorderExportFrame", UIParent);
	if not ok or not f then
		return;
	end
	pcall(function()
		f:SetWidth(560);
		f:SetHeight(200);
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 40);
		if f.SetFrameStrata then
			f:SetFrameStrata("DIALOG");
		end
		if f.SetBackdrop then
			f:SetBackdrop({
				bgFile = "Interface\\Buttons\\WHITE8X8",
				edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				edgeSize = 12,
				insets = { left = 3, right = 3, top = 3, bottom = 3 },
			});
			f:SetBackdropColor(0.05, 0.07, 0.1, 0.94);
			f:SetBackdropBorderColor(0.5, 0.78, 0.89, 1);
		end
		local box = CreateFrame("EditBox", "ASR_RunRecorderExportBox", f);
		box:SetMultiLine(true);
		box:SetWidth(528);
		box:SetHeight(150);
		box:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16);
		box:SetAutoFocus(false);
		if box.SetFontObject then
			box:SetFontObject(GameFontHighlightSmall);
		end
		box:SetText(text);
		box:HighlightText();
		box:SetScript("OnEscapePressed", function()
			f:Hide();
		end);
		local close = CreateFrame("Button", "ASR_RunRecorderExportClose", f, "UIPanelButtonTemplate");
		if not close then
			close = CreateFrame("Button", "ASR_RunRecorderExportClose", f);
		end
		close:SetWidth(80);
		close:SetHeight(22);
		close:SetPoint("BOTTOM", f, "BOTTOM", 0, 10);
		if close.SetText then
			close:SetText("Close");
		end
		close:SetScript("OnClick", function()
			f:Hide();
		end);
		f:Show();
	end);
end

-- ─── Slash commands ──────────────────────────────────────────────────────────

local function StatusText()
	if not db then
		InitDB();
	end
	local state;
	if not db.consented then
		state = "off (not opted in — type /asrrec on to start)";
	elseif not db.enabled then
		state = "off";
	elseif current then
		local t = RunTime() or 0;
		local z = current.zone and (current.zone.zname or current.zone.zone) or "?";
		state = string.format("recording %s %s  t=%d:%02d  snaps=%d  events=%d",
			z, current.id or "", math.floor(t / 60), math.floor(t) % 60,
			current.snapshotCount or 0, getn(current.events));
	elseif pending then
		state = "armed, waiting for movement or the run to start";
	else
		state = "idle";
	end
	local names = db.names and "names on" or "names hashed";
	local flush = dirty and "  unsaved (type /reload or log out)" or "";
	return string.format("%s  interval=%ds  stored runs=%d/%d  %s  schema=%d%s",
		state, db.interval, getn(db.runs), MAX_RUNS, names, SCHEMA, flush);
end

local function PrintLast()
	if not db then
		InitDB();
	end
	local run = current or db.runs[getn(db.runs)];
	if not run then
		Chat("No run recorded yet.");
		return;
	end
	local endInfo = run.ended;
	local start = run.start or {};
	local last = lastSnap or start;
	if not current then
		-- Rebuild a usable "last" from the end snapshot if present.
		local snaps = run.snapshots;
		if snaps and getn(snaps) > 0 then
			last = snaps[getn(snaps)];
		end
	end
	local r = (last and last.run) or start.run or {};
	local t = (endInfo and endInfo.t) or r.t or 0;
	local z = run.zone or {};
	local dealt = Num(r.dealt);
	local dps = t and t > 0 and math.floor(dealt / t + 0.5) or 0;
	local result = (endInfo and endInfo.result) or r.ph or (current and "in progress") or "?";
	Chat(string.format("%s  %s %s  %s  %d:%02d  lvl %s  %s kills  dealt %s (%s dps)",
		run.id or "?",
		z.zname or z.zone or "?",
		z.diff or "",
		tostring(result),
		math.floor(Num(t) / 60), math.floor(Num(t)) % 60,
		tostring(r.lvl or (start.run and start.run.lvl) or "?"),
		tostring(r.kills or 0),
		tostring(dealt),
		tostring(dps)));
	local meter = (last and last.meter) or start.meter or {};
	if getn(meter) > 0 then
		-- Sort a shallow copy by damage, show the top 5 (Run History style).
		local rows = {};
		for i = 1, getn(meter) do
			rows[i] = meter[i];
		end
		table.sort(rows, function(a, b)
			return Num(a.dmg) > Num(b.dmg);
		end);
		local n = math.min(5, getn(rows));
		local parts = {};
		for i = 1, n do
			local s = rows[i];
			local share = Num(s.share);
			local pct = share <= 1 and math.floor(share * 100 + 0.5) or math.floor(share + 0.5);
			table.insert(parts, string.format("%s %s (%d%%)", tostring(s.name or "?"), tostring(s.dmg or 0), pct));
		end
		Chat("Top skills: " .. table.concat(parts, ", "));
	end
	local sets = (last and last.sets) or start.sets or {};
	if getn(sets) > 0 then
		local parts = {};
		for i = 1, getn(sets) do
			local s = sets[i];
			local awakeN = 0;
			if s.bonuses then
				for j = 1, getn(s.bonuses) do
					if s.bonuses[j].awake then
						awakeN = awakeN + 1;
					end
				end
			end
			table.insert(parts, string.format("%s %d/%s (%d bonuses on)",
				tostring(s.name or "?"), Num(s.n), tostring(s.of or "?"), awakeN));
		end
		Chat("Sets: " .. table.concat(parts, "; "));
	end
	local nCards = run.cards and getn(run.cards) or 0;
	if nCards > 0 then
		Chat(string.format("Card choices recorded: %d (offers, picks, skips, rerolls, banishes).", nCards));
	end
	Chat("To save: /reload or log out, then copy WTF\\Account\\<ACCOUNT>\\SavedVariables\\ASR_RunRecorder.lua");
end

local function Usage()
	Chat("Commands: /asrrec status | on | off | export [last] | interval <5-30s> | mark <note> | last | clear | names on|off | save");
end

SLASH_ASRREC1 = "/asrrec";
SlashCmdList = SlashCmdList or {};
SlashCmdList["ASRREC"] = function(msg)
	if not db then
		InitDB();
	end
	msg = string.gsub(msg or "", "^%s+", "");
	msg = string.gsub(msg, "%s+$", "");
	local cmd, rest = string.match(msg, "^(%S+)%s*(.*)$");
	cmd = cmd and string.lower(cmd) or "status";
	if cmd == "status" or cmd == "help" then
		Chat(StatusText());
		if cmd == "help" then
			Usage();
		end
	elseif cmd == "on" then
		ConsentAndEnable();
		Chat(StatusText());
	elseif cmd == "off" then
		if current then
			EndRun("disabled", "stopped");
		end
		db.enabled = false;
		pending = false;
		awaitingRunLine = false;
		EnableUpdates(false);
		HideOptIn();
		Chat("Recording is off. Nothing new will be recorded. Type /asrrec on if you want to start again.");
	elseif cmd == "interval" then
		local n = tonumber(rest);
		if not n then
			Chat("Usage: /asrrec interval <seconds>. Current: " .. tostring(db.interval) .. "s (allowed " .. MIN_INTERVAL .. "–" .. MAX_INTERVAL .. ").");
			return;
		end
		if n < MIN_INTERVAL then
			n = MIN_INTERVAL;
		elseif n > MAX_INTERVAL then
			n = MAX_INTERVAL;
		end
		db.interval = n;
		Chat("Snapshot interval set to " .. n .. "s.");
	elseif cmd == "mark" then
		if rest == "" then
			Chat("Usage: /asrrec mark <note> — tag the current run at this moment.");
			return;
		end
		if not current then
			Chat("No run is being recorded. Start a run (or wait for movement) first.");
			return;
		end
		PushEvent("mark", { note = rest });
		AddSnapshot("mark");
		Chat("Marked: " .. rest);
	elseif cmd == "last" then
		PrintLast();
	elseif cmd == "clear" then
		local kept = current;
		db.runs = {};
		if kept then
			table.insert(db.runs, kept);
			Chat("Cleared stored runs. The run in progress was kept.");
			MarkDirty();
		else
			Chat("Cleared all stored runs.");
			MarkDirty();
		end
	elseif cmd == "names" or cmd == "privacy" then
		local arg = string.lower(rest or "");
		if arg == "on" or arg == "off" then
			db.names = (arg == "on");
			if db.names then
				Chat("New runs will include your character and realm name. Already stored runs are left as they are.");
			else
				AnonymizeStoredRuns();
				Chat("Character and realm names will be hashed. Already stored names were anonymized.");
			end
		else
			Chat(string.format("Names are %s. /asrrec names on  or  /asrrec names off",
				db.names and "ON (character and realm included)" or "OFF (hashed by default)"));
		end
	elseif cmd == "save" or cmd == "flush" then
		if dirty or (db.runs and getn(db.runs) > 0) then
			ShowSaveReminder();
		else
			Chat("Nothing to save yet. Play a run, then type /reload or log out.");
		end
	elseif cmd == "export" then
		local onlyLast = string.lower(rest or "") == "last";
		local n = PrepareExport(onlyLast);
		if n == 0 then
			Chat("Nothing to export yet. Opt in, play a run, then try /asrrec export again.");
		else
			ShowExportFrame(n);
		end
	else
		Usage();
	end
end;

-- Init now as well, so slash commands work if ADDON_LOADED already fired
-- (file loaded late in a test harness, or after a live /reload race).
if not db then
	InitDB();
end
HookAddonMessages();
