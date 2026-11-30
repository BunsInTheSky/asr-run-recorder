#!/usr/bin/env python3
"""Convert an ASR_RunRecorder SavedVariables file to JSON and CSV.

Usage:
  python3 parse_runlog.py path/to/ASR_RunRecorder.lua --out ./runlog
  python3 parse_runlog.py path/to/ASR_RunRecorder.lua --json-only

The input is the file the client writes to
  WTF\\Account\\<ACCOUNT>\\SavedVariables\\ASR_RunRecorder.lua
after a logout. It can also be a bare table (the parser accepts either
`ASR_RunRecorderDB = { ... }` or a raw `{ ... }`).
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import re
import sys
from typing import Any


# ─── A small Lua-table reader for the subset WoW SavedVariables uses ──────────

_NUM_RE = re.compile(r"[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?")
_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_KV_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\s*=")


class LuaError(ValueError):
    pass


class LuaReader:
    def __init__(self, text: str) -> None:
        # Drop comments, keep strings intact.
        self.text = _strip_comments(text)
        self.n = len(self.text)
        self.i = 0

    def peek(self) -> str:
        self._skip_ws()
        return self.text[self.i] if self.i < self.n else ""

    def _skip_ws(self) -> None:
        t, i, n = self.text, self.i, self.n
        while i < n and t[i] in " \t\r\n":
            i += 1
        self.i = i

    def _starts(self, s: str) -> bool:
        return self.text.startswith(s, self.i)

    def parse_value(self) -> Any:
        self._skip_ws()
        if self.i >= self.n:
            raise LuaError("unexpected end of file")
        ch = self.text[self.i]
        if ch == "{":
            return self.parse_table()
        if ch in ("'", '"'):
            return self.parse_string()
        if self._starts("["):
            # A key used as a value should not happen; treat as error.
            raise LuaError(f"unexpected '[' at {self.i}")
        if self.text[self.i : self.i + 3] == "nil" and _is_word_end(self.text, self.i + 3):
            self.i += 3
            return None
        if self.text[self.i : self.i + 4] == "true" and _is_word_end(self.text, self.i + 4):
            self.i += 4
            return True
        if self.text[self.i : self.i + 5] == "false" and _is_word_end(self.text, self.i + 5):
            self.i += 5
            return False
        return self.parse_number_or_name()

    def parse_number_or_name(self) -> Any:
        self._skip_ws()
        m = _NUM_RE.match(self.text, self.i)
        if m:
            self.i = m.end()
            s = m.group(0)
            if re.search(r"[.eE]", s):
                return float(s)
            try:
                return int(s)
            except ValueError:
                return float(s)
        m = _NAME_RE.match(self.text, self.i)
        if m:
            self.i = m.end()
            return m.group(0)
        raise LuaError(f"unreadable value at {self.i}: {self.text[self.i:self.i+20]!r}")

    def parse_string(self) -> str:
        q = self.text[self.i]
        if q not in ("'", '"'):
            raise LuaError("not a string")
        self.i += 1
        out = []
        t, i, n = self.text, self.i, self.n
        escapes = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\", '"': '"', "'": "'", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}
        while i < n:
            ch = t[i]
            if ch == q:
                self.i = i + 1
                return "".join(out)
            if ch == "\\":
                i += 1
                if i >= n:
                    break
                nxt = t[i]
                if nxt in escapes:
                    out.append(escapes[nxt])
                    i += 1
                elif nxt.isdigit():
                    j = i
                    while j < n and j < i + 3 and t[j].isdigit():
                        j += 1
                    out.append(chr(int(t[i:j]) % 256))
                    i = j
                else:
                    out.append(nxt)
                    i += 1
                continue
            out.append(ch)
            i += 1
        raise LuaError("unterminated string")

    def parse_key(self) -> Any:
        self._skip_ws()
        if self._starts("["):
            self.i += 1
            self._skip_ws()
            if self.peek() in ("'", '"'):
                key = self.parse_string()
            else:
                key = self.parse_value()
            self._skip_ws()
            if not self._starts("]"):
                raise LuaError(f"expected ] after key at {self.i}")
            self.i += 1
            return key
        m = _NAME_RE.match(self.text, self.i)
        if m:
            self.i = m.end()
            return m.group(0)
        raise LuaError(f"expected key at {self.i}: {self.text[self.i:self.i+20]!r}")

    def parse_table(self) -> Any:
        self._skip_ws()
        if not self._starts("{"):
            raise LuaError("expected {")
        self.i += 1
        arr: list[Any] = []
        obj: dict[Any, Any] = {}
        saw_key = False
        index = 1
        while True:
            self._skip_ws()
            if self._starts("}"):
                self.i += 1
                break
            if self.i >= self.n:
                raise LuaError("unterminated table")
            # Lookahead: is this a key=value or a list value?
            save = self.i
            is_kv = False
            try:
                if self.peek() == "[" or _KV_RE.match(self.text, self.i):
                    is_kv = True
            except Exception:
                is_kv = False
            if is_kv:
                key = self.parse_key()
                self._skip_ws()
                if not self._starts("="):
                    # '[' list value that we misread; shouldn't happen often.
                    self.i = save
                    is_kv = False
                else:
                    self.i += 1
                    val = self.parse_value()
                    if isinstance(key, int) and key == index and not saw_key and not obj:
                        arr.append(val)
                        index += 1
                    else:
                        saw_key = True
                        obj[key] = val
            if not is_kv:
                val = self.parse_value()
                arr.append(val)
                index += 1
            self._skip_ws()
            if self._starts(",") or self._starts(";"):
                self.i += 1
                continue
            if self._starts("}"):
                self.i += 1
                break
            raise LuaError(f"expected , or }} at {self.i}: {self.text[self.i:self.i+20]!r}")
        if obj and arr:
            # Mixed table: put array entries at 1-based keys that are free.
            for i, v in enumerate(arr, start=1):
                if i not in obj:
                    obj[i] = v
            return _normalize_keys(obj)
        if obj:
            return _normalize_keys(obj)
        return arr


def _is_word_end(text: str, i: int) -> bool:
    return i >= len(text) or not (text[i].isalnum() or text[i] == "_")


def _strip_comments(text: str) -> str:
    """Remove `-- ...` and `--[[ ... ]]` comments, leaving strings alone."""
    out = []
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch in ("'", '"'):
            q = ch
            out.append(ch)
            i += 1
            while i < n:
                c = text[i]
                out.append(c)
                i += 1
                if c == "\\" and i < n:
                    out.append(text[i])
                    i += 1
                    continue
                if c == q:
                    break
            continue
        if text.startswith("--[[", i):
            end = text.find("]]", i + 4)
            if end < 0:
                break
            i = end + 2
            out.append(" ")
            continue
        if text.startswith("--", i):
            end = text.find("\n", i)
            if end < 0:
                break
            i = end
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _normalize_keys(obj: dict[Any, Any]) -> dict[Any, Any]:
    """Turn a dense 1..n integer-key dict into a list; stringify other keys."""
    keys = list(obj.keys())
    if keys and all(isinstance(k, int) for k in keys):
        mx = max(keys)
        mn = min(keys)
        if mn == 1 and mx == len(keys):
            return [obj[i] for i in range(1, mx + 1)]
    out = {}
    for k, v in obj.items():
        out[k if isinstance(k, str) else str(k)] = v
    return out


def parse_savedvariables(text: str) -> Any:
    # WoW files often start with a BOM or `ASR_RunRecorderDB = {`.
    if text and text[0] == "\ufeff":
        text = text[1:]
    reader = LuaReader(text)
    reader._skip_ws()
    # Optional assignment: Name = <value>
    m = _KV_RE.match(reader.text, reader.i)
    if m:
        reader.i = m.end()
    value = reader.parse_value()
    return value


# ─── Expand diffs and write outputs ───────────────────────────────────────────

SNAP_TABLES = (
    "run",
    "stats",
    "runstats",
    "caps",
    "spells",
    "abilities",
    "gear",
    "armor",
    "sets",
    "powers",
    "meter",
    "healing",
    "bossmeter",
    "taken",
)


def hydrate_snapshots(run: dict[str, Any]) -> list[dict[str, Any]]:
    """Turn start + diffs into a list of full snapshots."""
    start = run.get("start") or {}
    state: dict[str, Any] = {}
    for key in SNAP_TABLES:
        if key in start:
            state[key] = start[key]
    state["t"] = start.get("t")
    out = [dict(state)]
    out[0]["reason"] = "start"
    for snap in run.get("snapshots") or []:
        if not isinstance(snap, dict):
            continue
        for key in SNAP_TABLES:
            if key in snap:
                state[key] = snap[key]
        if "t" in snap:
            state["t"] = snap["t"]
        row = dict(state)
        row["reason"] = snap.get("reason") or "tick"
        out.append(row)
    return out


def _zone_title(zone: dict[str, Any] | None) -> str:
    zone = zone or {}
    name = zone.get("zname") or zone.get("zone") or ""
    bits = [name, zone.get("diff") or ""]
    heroic = zone.get("heroic") or 0
    try:
        heroic = int(heroic)
    except (TypeError, ValueError):
        heroic = 0
    if heroic:
        bits.append(f"Heroic {heroic}")
    return " ".join(b for b in bits if b).strip()


def _num(v: Any, default: float = 0.0) -> float:
    try:
        if v is None or v == "":
            return default
        return float(v)
    except (TypeError, ValueError):
        return default


def write_csvs(runs: list[dict[str, Any]], out_dir: str) -> None:
    os.makedirs(out_dir, exist_ok=True)

    run_rows = []
    snap_rows = []
    spell_rows = []
    meter_rows = []
    event_rows = []
    card_rows = []

    for idx, run in enumerate(runs, start=1):
        zone = run.get("zone") or {}
        char = run.get("character") or {}
        ended = run.get("ended") or {}
        summary = ended.get("summary") or {}
        start = run.get("start") or {}
        start_run = start.get("run") or {}
        last = (hydrate_snapshots(run) or [{}])[-1]
        last_run = last.get("run") or start_run
        t = _num(ended.get("t") if ended else last.get("t"), _num(last_run.get("t")))
        dealt = _num(last_run.get("dealt"), _num(summary.get("dealt")))
        taken = _num(last_run.get("taken"), _num(summary.get("taken")))
        run_rows.append(
            {
                "index": idx,
                "id": run.get("id"),
                "startedAt": run.get("startedAt"),
                "endedAt": ended.get("at"),
                "result": ended.get("result") or summary.get("result") or last_run.get("ph"),
                "startReason": run.get("startReason"),
                "endReason": ended.get("reason"),
                "character": char.get("name"),
                "realm": char.get("realm"),
                "names": run.get("names"),
                "class": char.get("class") or zone.get("class"),
                "hero": char.get("hero") or zone.get("hero"),
                "gameVersion": run.get("gameVersion"),
                "serverBuild": run.get("serverBuild"),
                "addon": run.get("addon"),
                "zone": zone.get("zone"),
                "zoneName": zone.get("zname"),
                "difficulty": zone.get("diff"),
                "difficultyTier": zone.get("dt"),
                "heroic": zone.get("heroic"),
                "affixes": zone.get("affixes") or zone.get("aff"),
                "t": t,
                "level": last_run.get("lvl") or summary.get("lvl"),
                "kills": last_run.get("kills") or summary.get("kills"),
                "elites": last_run.get("ek") or summary.get("elites"),
                "guardians": last_run.get("gu") or last_run.get("gk") or summary.get("guardians"),
                "bosses": last_run.get("bo") or last_run.get("bk") or summary.get("bosses"),
                "dealt": dealt,
                "taken": taken,
                "dps": round(dealt / t, 1) if t > 0 else 0,
                "gold": last_run.get("gt") or last_run.get("gold") or summary.get("gold"),
                "caches": last_run.get("ca") or last_run.get("ck") or summary.get("caches"),
                "snapshots": run.get("snapshotCount"),
                "events": len(run.get("events") or []),
                "truncated": bool(run.get("truncated")),
                "title": _zone_title(zone),
                "ghost": bool(run.get("ghost")),
            }
        )

        for s_i, snap in enumerate(hydrate_snapshots(run)):
            r = snap.get("run") or {}
            st = snap.get("stats") or {}
            rs = snap.get("runstats") or {}
            caps = snap.get("caps") or {}
            snap_rows.append(
                {
                    "runIndex": idx,
                    "runId": run.get("id"),
                    "snapshot": s_i,
                    "reason": snap.get("reason"),
                    "t": snap.get("t"),
                    "ph": r.get("ph"),
                    "lvl": r.get("lvl"),
                    "kills": r.get("kills"),
                    "dealt": r.get("dealt"),
                    "taken": r.get("taken"),
                    "gold": r.get("gold"),
                    "hp": r.get("hp"),
                    "hpm": r.get("hpm"),
                    "xp": r.get("xp"),
                    "xpn": r.get("xpn"),
                    "stats_dmg": st.get("dmg"),
                    "stats_cd": st.get("cd"),
                    "stats_crit": st.get("crit"),
                    "ghp": st.get("ghp"),
                    "gdmg": st.get("gdmg"),
                    "gcd": st.get("gcd"),
                    "gcrit": st.get("gcrit"),
                    "garm": st.get("garm"),
                    "gecho": st.get("gecho"),
                    "runstats_dmg": rs.get("dmg"),
                    "runstats_crit": rs.get("crit"),
                    "runstats_critd": rs.get("critd"),
                    "runstats_cdr": rs.get("cdr"),
                    "runstats_echo": rs.get("echo"),
                    "runstats_red": rs.get("red"),
                    "cap_cdr": caps.get("cdr"),
                    "cap_crit": caps.get("crit"),
                    "cap_red": caps.get("red"),
                    "cap_echo": caps.get("echo"),
                    "cap_haste": caps.get("haste"),
                    "spells": len(snap.get("spells") or []),
                    "meterRows": len(snap.get("meter") or []),
                }
            )
            for sp in snap.get("spells") or []:
                if not isinstance(sp, dict):
                    continue
                spell_rows.append(
                    {
                        "runIndex": idx,
                        "runId": run.get("id"),
                        "snapshot": s_i,
                        "t": snap.get("t"),
                        "reason": snap.get("reason"),
                        "key": sp.get("key"),
                        "spell": sp.get("spell"),
                        "rank": sp.get("rank"),
                        "cd": sp.get("cd"),
                        "cdmax": sp.get("cdmax"),
                    }
                )
            for kind, rows in (
                ("damage", snap.get("meter") or []),
                ("healing", snap.get("healing") or []),
                ("boss", snap.get("bossmeter") or []),
            ):
                for m in rows:
                    if not isinstance(m, dict):
                        continue
                    meter_rows.append(
                        {
                            "runIndex": idx,
                            "runId": run.get("id"),
                            "snapshot": s_i,
                            "t": snap.get("t"),
                            "reason": snap.get("reason"),
                            "kind": kind,
                            "name": m.get("name"),
                            "spell": m.get("spell"),
                            "dmg": m.get("dmg"),
                            "dps": m.get("dps"),
                            "share": m.get("share"),
                            "proc": m.get("proc"),
                        }
                    )

        for ch in run.get("cards") or []:
            if not isinstance(ch, dict):
                continue
            offered = ch.get("offered") or ch.get("cards") or []
            if ch.get("action") == "offer" and isinstance(offered, list) and offered:
                for pos, card in enumerate(offered, start=1):
                    if not isinstance(card, dict):
                        continue
                    card_rows.append(
                        {
                            "runIndex": idx,
                            "runId": run.get("id"),
                            "t": ch.get("t"),
                            "action": "offer",
                            "n": ch.get("n"),
                            "kind": ch.get("kind"),
                            "src": ch.get("src"),
                            "lvl": ch.get("lvl"),
                            "index": pos,
                            "key": card.get("key") or card.get("name"),
                            "name": card.get("name"),
                            "spell": card.get("spell"),
                            "rank": card.get("rank"),
                            "rarity": card.get("rarity"),
                            "new": card.get("new"),
                            "lines": card.get("lines"),
                            "mode": card.get("mode"),
                            "slot": card.get("slot"),
                            "effect": card.get("effect"),
                            "tip": card.get("tip"),
                            "rr": ch.get("rr"),
                            "bn": ch.get("bn"),
                            "sk": ch.get("sk"),
                        }
                    )
            else:
                card = ch.get("card") or {}
                if not isinstance(card, dict):
                    card = {}
                card_rows.append(
                    {
                        "runIndex": idx,
                        "runId": run.get("id"),
                        "t": ch.get("t"),
                        "action": ch.get("action"),
                        "n": ch.get("n"),
                        "kind": ch.get("kind"),
                        "src": ch.get("src"),
                        "lvl": ch.get("lvl"),
                        "index": ch.get("index"),
                        "key": card.get("key") or card.get("name") or ch.get("key"),
                        "name": card.get("name"),
                        "spell": card.get("spell"),
                        "rank": card.get("rank"),
                        "rarity": card.get("rarity"),
                        "new": card.get("new"),
                        "lines": card.get("lines"),
                        "mode": card.get("mode"),
                        "slot": card.get("slot"),
                        "effect": card.get("effect"),
                        "tip": card.get("tip"),
                    }
                )

        for ev in run.get("events") or []:
            if not isinstance(ev, dict):
                continue
            event_rows.append(
                {
                    "runIndex": idx,
                    "runId": run.get("id"),
                    "t": ev.get("t"),
                    "kind": ev.get("kind"),
                    "name": ev.get("name") or ev.get("note"),
                    "lvl": ev.get("lvl"),
                    "from": ev.get("from"),
                    "index": ev.get("index"),
                    "result": ev.get("result"),
                    "ph": ev.get("ph"),
                    "note": ev.get("note"),
                }
            )

    def dump(name: str, rows: list[dict[str, Any]]) -> None:
        path = os.path.join(out_dir, name)
        if not rows:
            # Still write a header-only file so the set of outputs is stable.
            with open(path, "w", newline="", encoding="utf-8") as f:
                f.write("")
            return
        fields: list[str] = []
        seen = set()
        for row in rows:
            for k in row:
                if k not in seen:
                    seen.add(k)
                    fields.append(k)
        with open(path, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=fields)
            w.writeheader()
            w.writerows(rows)

    dump("runs.csv", run_rows)
    dump("snapshots.csv", snap_rows)
    dump("spells.csv", spell_rows)
    dump("meter.csv", meter_rows)
    dump("events.csv", event_rows)
    dump("cards.csv", card_rows)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("input", help="Path to ASR_RunRecorder.lua (SavedVariables)")
    ap.add_argument("--out", default="runlog", help="Output directory (default: ./runlog)")
    ap.add_argument("--json-only", action="store_true", help="Write only runs.json")
    ap.add_argument("--keep-ghosts", action="store_true",
                    help="Keep the empty duplicate records 1.0.0 wrote after a run ended (dropped by default)")
    args = ap.parse_args(argv)

    with open(args.input, "r", encoding="utf-8-sig") as f:
        text = f.read()
    # The add-on's own code file has the same name as the SavedVariables log.
    if "CreateFrame(" in text or "local function" in text:
        print("This is the add-on's code file (Interface\\AddOns\\ASR_RunRecorder\\ASR_RunRecorder.lua), "
              "not a run log. Send WTF\\Account\\<ACCOUNT>\\SavedVariables\\ASR_RunRecorder.lua instead.",
              file=sys.stderr)
        return 3
    try:
        data = parse_savedvariables(text)
    except LuaError as e:
        print(f"parse error: {e}", file=sys.stderr)
        return 2

    if not isinstance(data, dict):
        print("expected ASR_RunRecorderDB to be a table", file=sys.stderr)
        return 2

    runs = data.get("runs") or []
    if isinstance(runs, dict):
        # 1-based lua array stored as a map
        runs = [runs[k] for k in sorted(runs, key=lambda x: int(x) if str(x).isdigit() else str(x))]

    # Recorder 1.0.0 opened 1-4 empty records per run on the death/victory
    # screen (startReason "run", same id as a real record, t frozen at the end).
    # Drop those unless asked; if a run exists only as ghosts, keep the first
    # one and mark it so the end state is still visible.
    real_ids = {r.get("id") for r in runs if isinstance(r, dict) and r.get("startReason") != "run"}
    kept, seen_ghost, dropped = [], set(), 0
    for r in runs:
        if not isinstance(r, dict):
            continue
        if r.get("startReason") == "run":
            rid = r.get("id")
            if not args.keep_ghosts and (rid in real_ids or rid in seen_ghost):
                dropped += 1
                continue
            r["ghost"] = True
            seen_ghost.add(rid)
        kept.append(r)
    runs = kept
    if dropped:
        print(f"Dropped {dropped} duplicate post-run record(s) (recorder 1.0.0 bug); use --keep-ghosts to keep them")

    os.makedirs(args.out, exist_ok=True)
    json_path = os.path.join(args.out, "runs.json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(
            {
                "schema": data.get("schema"),
                "version": data.get("version"),
                "interval": data.get("interval"),
                "runs": runs,
            },
            f,
            indent=2,
            ensure_ascii=False,
        )
        f.write("\n")

    if not args.json_only:
        write_csvs(runs, args.out)

    print(f"Wrote {len(runs)} run(s) to {os.path.abspath(args.out)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
