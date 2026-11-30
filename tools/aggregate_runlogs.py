#!/usr/bin/env python3
"""Aggregate submitted ASR Run Recorder logs into CSVs and one workbook.

Usage:
  python3 aggregate_runlogs.py FOLDER_OF_LOGS [--out OUTDIR]
  python3 aggregate_runlogs.py folder1 folder2 --out ./asr-out

Accepts the full SavedVariables file (ASR_RunRecorder.lua) and the
run-only export (ASR_RunRecorderExport.lua). Looks for .lua files in
each folder, including subfolders.

Requires only Python 3 (3.9+). No extra packages.

By default, character names that were not already hashed are redacted
in the output. Use --keep-names to leave them as they arrived.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
import statistics
import sys
import traceback
from collections import defaultdict
from pathlib import Path
from typing import Any
from zipfile import ZIP_DEFLATED, ZipFile

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

try:
    from parse_runlog import LuaError, hydrate_snapshots, parse_savedvariables
except ImportError as e:  # pragma: no cover - clearly reported for users
    sys.stderr.write(
        "Could not import parse_runlog.py from the same folder as this script.\n"
        f"({e})\n"
    )
    sys.exit(2)


def _num(v: Any, default: float = 0.0) -> float:
    try:
        if v is None or v == "":
            return default
        return float(v)
    except (TypeError, ValueError):
        return default


def _is_addon_source(text: str) -> bool:
    return "CreateFrame(" in text or "local function" in text or "SLASH_ASRREC" in text


def _as_list(runs: Any) -> list[dict[str, Any]]:
    if isinstance(runs, list):
        return [r for r in runs if isinstance(r, dict)]
    if isinstance(runs, dict):
        def keyfn(k: Any) -> Any:
            try:
                return int(k)
            except (TypeError, ValueError):
                return str(k)

        return [runs[k] for k in sorted(runs, key=keyfn) if isinstance(runs[k], dict)]
    return []


def drop_ghosts(runs: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], int]:
    real_ids = {r.get("id") for r in runs if r.get("startReason") != "run"}
    kept, seen_ghost, dropped = [], set(), 0
    for r in runs:
        if r.get("startReason") == "run":
            rid = r.get("id")
            if rid in real_ids or rid in seen_ghost:
                dropped += 1
                continue
            r = dict(r)
            r["ghost"] = True
            seen_ghost.add(rid)
        kept.append(r)
    return kept, dropped


def game_version_of(run: dict[str, Any]) -> str:
    for key in ("gameVersion", "serverBuild"):
        v = run.get(key)
        if v is not None and str(v).strip() and str(v) != "unknown":
            return str(v)
    return "unknown"


def addon_version_of(run: dict[str, Any]) -> str:
    v = run.get("addon")
    if v is not None and str(v).strip():
        return str(v)
    return "unknown"


def class_of(run: dict[str, Any]) -> str:
    char = run.get("character") or {}
    zone = run.get("zone") or {}
    return str(char.get("class") or zone.get("class") or "unknown")


def looks_hashed(name: Any) -> bool:
    return isinstance(name, str) and bool(re.match(r"^anon_[0-9a-fA-F]+$", name))


def redact_value(value: Any) -> str:
    s = "" if value is None else str(value)
    digest = hashlib.sha256(s.encode("utf-8", errors="replace")).hexdigest()[:10]
    return "redacted_" + digest


def redact_run(run: dict[str, Any]) -> dict[str, Any]:
    """Return a shallow-copied run with obvious name fields redacted."""
    run = dict(run)
    char = dict(run.get("character") or {})
    zone = dict(run.get("zone") or {})
    raw_name = char.get("name")
    for bag, keys in ((char, ("name", "realm", "hero")), (zone, ("hero",))):
        for key in keys:
            val = bag.get(key)
            if val and not looks_hashed(val):
                # Keep hero if it is clearly a class/hero title later; in ASR it
                # is often the character name, so redact whenever it matches
                # the character name or does not look hashed.
                if key == "hero" and raw_name and str(val) != str(raw_name) and looks_hashed(raw_name):
                    continue
                bag[key] = redact_value(val)
    if char:
        run["character"] = char
    if zone:
        run["zone"] = zone
    return run


def run_score(run: dict[str, Any]) -> tuple:
    """Higher is better when the same run id appears in more than one file."""
    ended = 1 if run.get("ended") else 0
    ghost = 0 if run.get("ghost") else 1
    snaps = _num(run.get("snapshotCount"), len(run.get("snapshots") or []))
    events = len(run.get("events") or [])
    cards = len(run.get("cards") or [])
    has_versions = 1 if game_version_of(run) != "unknown" and addon_version_of(run) != "unknown" else 0
    start = run.get("start") or {}
    richness = 0
    if isinstance(start, dict):
        richness += len(start.get("meter") or []) + len(start.get("spells") or [])
    return (ghost, ended, has_versions, snaps, events, cards, richness)


def extract_runs(data: Any) -> list[dict[str, Any]]:
    if not isinstance(data, dict):
        raise ValueError("file did not contain a table")
    runs = _as_list(data.get("runs"))
    if not runs:
        raise ValueError("no runs table found")
    return runs


def iter_lua_files(roots: list[Path]) -> list[Path]:
    found: list[Path] = []
    seen = set()
    for root in roots:
        root = root.resolve()
        if root.is_file() and root.suffix.lower() == ".lua":
            if root not in seen:
                found.append(root)
                seen.add(root)
            continue
        if not root.is_dir():
            continue
        for path in sorted(root.rglob("*.lua")):
            if path.resolve() not in seen:
                found.append(path)
                seen.add(path.resolve())
    return found


def load_file(path: Path) -> tuple[list[dict[str, Any]], list[str]]:
    """Return (runs, warnings). Raises on hard failure."""
    text = path.read_text(encoding="utf-8-sig", errors="replace")
    warnings: list[str] = []
    if _is_addon_source(text):
        raise ValueError("this is the add-on source file, not a saved log")
    data = parse_savedvariables(text)
    runs = extract_runs(data)
    runs, dropped = drop_ghosts(runs)
    if dropped:
        warnings.append(f"dropped {dropped} duplicate 1.0.0 post-run record(s)")
    # Stamp missing versions so later grouping is stable.
    for run in runs:
        if not run.get("gameVersion"):
            run["gameVersion"] = game_version_of(run)
        if not run.get("addon"):
            run["addon"] = addon_version_of(run)
        if not run.get("id"):
            warnings.append("a run was missing an id")
    return runs, warnings


# ─── Metrics ──────────────────────────────────────────────────────────────────

def run_duration(run: dict[str, Any]) -> float:
    ended = run.get("ended") or {}
    if ended.get("t") is not None:
        return _num(ended.get("t"))
    snaps = hydrate_snapshots(run)
    if snaps and snaps[-1].get("t") is not None:
        return _num(snaps[-1].get("t"))
    start = (run.get("start") or {}).get("run") or {}
    return _num(start.get("t"))


def last_run_stats(run: dict[str, Any]) -> dict[str, Any]:
    ended = run.get("ended") or {}
    summary = ended.get("summary") or {}
    snaps = hydrate_snapshots(run)
    last = snaps[-1] if snaps else {}
    last_run = last.get("run") or (run.get("start") or {}).get("run") or {}
    t = _num(ended.get("t") if ended else last.get("t"), _num(last_run.get("t")))
    dealt = _num(last_run.get("dealt"), _num(summary.get("dealt")))
    return {
        "t": t,
        "dealt": dealt,
        "taken": _num(last_run.get("taken"), _num(summary.get("taken"))),
        "lvl": last_run.get("lvl") if last_run.get("lvl") is not None else summary.get("lvl"),
        "kills": last_run.get("kills") if last_run.get("kills") is not None else summary.get("kills"),
        "bosses": last_run.get("bo") or last_run.get("bk") or summary.get("bosses"),
        "dps": (dealt / t) if t > 0 else 0.0,
        "result": ended.get("result") or summary.get("result") or last_run.get("ph"),
        "ph": last_run.get("ph"),
    }


def level_points(run: dict[str, Any]) -> list[tuple[float, float]]:
    points: list[tuple[float, float]] = []
    start_run = (run.get("start") or {}).get("run") or {}
    if start_run.get("lvl") is not None:
        points.append((_num(start_run.get("t")), _num(start_run.get("lvl"), 1)))
    for ev in run.get("events") or []:
        if ev.get("kind") == "level" and ev.get("lvl") is not None:
            points.append((_num(ev.get("t")), _num(ev.get("lvl"))))
    for snap in hydrate_snapshots(run):
        r = snap.get("run") or {}
        if r.get("lvl") is not None and snap.get("t") is not None:
            points.append((_num(snap.get("t")), _num(r.get("lvl"))))
    points.sort()
    return points


def level_at_time(points: list[tuple[float, float]], t: float) -> float | None:
    if not points:
        return None
    lvl = points[0][1]
    for pt, lv in points:
        if pt <= t:
            lvl = lv
        else:
            break
    return lvl


def summarize_runs(runs: list[dict[str, Any]], sources: dict[str, str]) -> list[dict[str, Any]]:
    rows = []
    for run in runs:
        zone = run.get("zone") or {}
        char = run.get("character") or {}
        stats = last_run_stats(run)
        rows.append(
            {
                "id": run.get("id"),
                "source": sources.get(id(run)) or sources.get(str(run.get("id")), ""),
                "gameVersion": game_version_of(run),
                "addon": addon_version_of(run),
                "class": class_of(run),
                "hero": char.get("hero") or zone.get("hero"),
                "character": char.get("name"),
                "difficulty": zone.get("diff"),
                "difficultyTier": zone.get("dt"),
                "heroic": zone.get("heroic"),
                "affixes": zone.get("affixes") or zone.get("aff"),
                "zone": zone.get("zname") or zone.get("zone"),
                "result": stats["result"],
                "t": stats["t"],
                "level": stats["lvl"],
                "kills": stats["kills"],
                "bosses": stats["bosses"],
                "dealt": stats["dealt"],
                "taken": stats["taken"],
                "dps": round(stats["dps"], 1),
                "snapshots": run.get("snapshotCount") or len(run.get("snapshots") or []),
                "events": len(run.get("events") or []),
                "cards": len(run.get("cards") or []),
                "truncated": bool(run.get("truncated")),
                "ghost": bool(run.get("ghost")),
            }
        )
    return rows


def level_by_minute(runs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    buckets: dict[tuple[str, str, int], list[float]] = defaultdict(list)
    for run in runs:
        points = level_points(run)
        if not points:
            continue
        duration = run_duration(run)
        last_min = int(duration // 60)
        gv, cls = game_version_of(run), class_of(run)
        for minute in range(0, last_min + 1):
            t = minute * 60
            if t > duration:
                break
            lvl = level_at_time(points, t)
            if lvl is not None:
                buckets[(gv, cls, minute)].append(lvl)
    rows = []
    for (gv, cls, minute), vals in sorted(buckets.items()):
        rows.append(
            {
                "gameVersion": gv,
                "class": cls,
                "minute": minute,
                "runs": len(vals),
                "meanLevel": round(statistics.fmean(vals), 3),
                "medianLevel": statistics.median(vals),
                "minLevel": min(vals),
                "maxLevel": max(vals),
            }
        )
    return rows


def dps_by_hero_level(runs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    # Per-run observations, then aggregate.
    per: dict[tuple[str, str, int], dict[str, list[float]]] = defaultdict(
        lambda: {"at": [], "during": []}
    )
    for run in runs:
        snaps = hydrate_snapshots(run)
        by_lvl: dict[int, list[tuple[float, float]]] = defaultdict(list)
        for snap in snaps:
            r = snap.get("run") or {}
            if r.get("lvl") is None or snap.get("t") is None:
                continue
            lvl = int(_num(r.get("lvl")))
            t = _num(snap.get("t"))
            dealt = _num(r.get("dealt"))
            by_lvl[lvl].append((t, dealt))
        gv, cls = game_version_of(run), class_of(run)
        for lvl, series in by_lvl.items():
            series.sort()
            t1, d1 = series[0]
            t2, d2 = series[-1]
            at = (d2 / t2) if t2 > 0 else None
            during = ((d2 - d1) / (t2 - t1)) if t2 > t1 else None
            if at is not None:
                per[(gv, cls, lvl)]["at"].append(at)
            if during is not None:
                per[(gv, cls, lvl)]["during"].append(during)
    rows = []
    for (gv, cls, lvl), bags in sorted(per.items()):
        row: dict[str, Any] = {
            "gameVersion": gv,
            "class": cls,
            "heroLevel": lvl,
            "runsAtLevel": len(bags["at"]),
            "runsWithDuringDps": len(bags["during"]),
        }
        if bags["at"]:
            row["meanDpsAtLevel"] = round(statistics.fmean(bags["at"]), 1)
            row["medianDpsAtLevel"] = round(statistics.median(bags["at"]), 1)
        if bags["during"]:
            row["meanDpsDuringLevel"] = round(statistics.fmean(bags["during"]), 1)
            row["medianDpsDuringLevel"] = round(statistics.median(bags["during"]), 1)
        rows.append(row)
    return rows


def card_rates(runs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    # offers counted per hand row; picks/skips/etc. against that card key.
    stats: dict[tuple, dict[str, Any]] = {}

    def key_of(card: dict[str, Any] | None, fallback: Any = None) -> str:
        card = card or {}
        return str(card.get("key") or card.get("name") or fallback or "unknown")

    for run in runs:
        gv, cls = game_version_of(run), class_of(run)
        for ch in run.get("cards") or []:
            if not isinstance(ch, dict):
                continue
            action = ch.get("action")
            kind = ch.get("kind") or ""
            if action == "offer":
                offered = ch.get("cards") or ch.get("offered") or []
                if not isinstance(offered, list):
                    continue
                for card in offered:
                    if not isinstance(card, dict):
                        continue
                    k = (gv, cls, kind, key_of(card), card.get("rarity"), card.get("name"))
                    row = stats.setdefault(
                        k,
                        {
                            "gameVersion": gv,
                            "class": cls,
                            "kind": kind,
                            "key": key_of(card),
                            "name": card.get("name"),
                            "rarity": card.get("rarity"),
                            "offers": 0,
                            "picks": 0,
                            "skips": 0,
                            "rerolls": 0,
                            "banishes": 0,
                            "closes": 0,
                        },
                    )
                    row["offers"] += 1
            else:
                card = ch.get("card") if isinstance(ch.get("card"), dict) else {}
                k = (gv, cls, kind, key_of(card, ch.get("key")), card.get("rarity"), card.get("name"))
                row = stats.setdefault(
                    k,
                    {
                        "gameVersion": gv,
                        "class": cls,
                        "kind": kind,
                        "key": key_of(card, ch.get("key")),
                        "name": card.get("name"),
                        "rarity": card.get("rarity"),
                        "offers": 0,
                        "picks": 0,
                        "skips": 0,
                        "rerolls": 0,
                        "banishes": 0,
                        "closes": 0,
                    },
                )
                bucket = {
                    "pick": "picks",
                    "skip": "skips",
                    "reroll": "rerolls",
                    "banish": "banishes",
                    "close": "closes",
                }.get(str(action or ""))
                if bucket:
                    row[bucket] += 1
    rows = []
    for row in stats.values():
        offers = row["offers"]
        row["pickRate"] = round(row["picks"] / offers, 4) if offers else ""
        rows.append(row)
    rows.sort(key=lambda r: (r["gameVersion"], r["class"], r["kind"], str(r["key"])))
    return rows


def version_summary(runs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    bags: dict[tuple[str, str], int] = defaultdict(int)
    for run in runs:
        bags[(game_version_of(run), addon_version_of(run))] += 1
    return [
        {"gameVersion": gv, "addon": addon, "runs": n}
        for (gv, addon), n in sorted(bags.items())
    ]


# ─── Writers ──────────────────────────────────────────────────────────────────

def write_csv(path: Path, rows: list[dict[str, Any]], fields: list[str] | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not fields:
        fields = []
        seen = set()
        for row in rows:
            for k in row:
                if k not in seen:
                    seen.add(k)
                    fields.append(k)
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields or ["_empty"], extrasaction="ignore")
        if fields:
            w.writeheader()
            w.writerows(rows)


def _col_name(i: int) -> str:
    name = ""
    i += 1
    while i:
        i, rem = divmod(i - 1, 26)
        name = chr(65 + rem) + name
    return name


def _xlsx_escape(text: str) -> str:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def write_xlsx(path: Path, sheets: list[tuple[str, list[dict[str, Any]]]]) -> None:
    """Minimal .xlsx writer (stdlib only)."""
    # Shared strings + inline-ish sheet XML.
    strings: list[str] = []
    index: dict[str, int] = {}

    def sid(s: str) -> int:
        if s not in index:
            index[s] = len(strings)
            strings.append(s)
        return index[s]

    sheet_xmls: list[tuple[str, str]] = []
    for name, rows in sheets:
        fields: list[str] = []
        seen = set()
        for row in rows:
            for k in row:
                if k not in seen:
                    seen.add(k)
                    fields.append(k)
        if not fields:
            fields = ["_empty"]
        lines = [
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>',
            '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
            "<sheetData>",
        ]
        # header
        cells = []
        for c, field in enumerate(fields):
            cells.append(
                f'<c r="{_col_name(c)}1" t="s"><v>{sid(field)}</v></c>'
            )
        lines.append(f'<row r="1">{"".join(cells)}</row>')
        for r_i, row in enumerate(rows, start=2):
            cells = []
            for c, field in enumerate(fields):
                val = row.get(field, "")
                ref = f"{_col_name(c)}{r_i}"
                if val is None or val == "":
                    continue
                if isinstance(val, bool):
                    cells.append(f'<c r="{ref}" t="s"><v>{sid("TRUE" if val else "FALSE")}</v></c>')
                elif isinstance(val, (int, float)) and not isinstance(val, bool):
                    cells.append(f'<c r="{ref}"><v>{val}</v></c>')
                else:
                    cells.append(f'<c r="{ref}" t="s"><v>{sid(str(val))}</v></c>')
            lines.append(f'<row r="{r_i}">{"".join(cells)}</row>')
        lines.append("</sheetData></worksheet>")
        safe = re.sub(r"[^\w ]+", "", name)[:31] or "Sheet"
        sheet_xmls.append((safe, "\n".join(lines)))

    sst_items = []
    for s in strings:
        sst_items.append(f'<si><t xml:space="preserve">{_xlsx_escape(s)}</t></si>')
    sst = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'count="{len(strings)}" uniqueCount="{len(strings)}">{"".join(sst_items)}</sst>'
    )
    workbook_sheets = []
    rels = []
    ctypes = [
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>',
        '<Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>',
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>',
    ]
    for i, (name, _) in enumerate(sheet_xmls, start=1):
        workbook_sheets.append(f'<sheet name="{_xlsx_escape(name)}" sheetId="{i}" r:id="rId{i}"/>')
        rels.append(
            f'<Relationship Id="rId{i}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet{i}.xml"/>'
        )
        ctypes.append(
            f'<Override PartName="/xl/worksheets/sheet{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        )
    rels.append(
        '<Relationship Id="rIdSs" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>'
    )
    rels.append(
        '<Relationship Id="rIdSt" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        f'<sheets>{"".join(workbook_sheets)}</sheets></workbook>'
    )
    styles = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>'
        '<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
        '<borders count="1"><border/></borders>'
        '<cellStyleXfs count="1"><xf/></cellStyleXfs>'
        '<cellXfs count="1"><xf/></cellXfs>'
        "</styleSheet>"
    )
    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        + "".join(ctypes)
        + "</Types>"
    )
    root_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        "</Relationships>"
    )
    wb_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        + "".join(rels)
        + "</Relationships>"
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w", ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", content_types)
        z.writestr("_rels/.rels", root_rels)
        z.writestr("xl/workbook.xml", workbook)
        z.writestr("xl/_rels/workbook.xml.rels", wb_rels)
        z.writestr("xl/sharedStrings.xml", sst)
        z.writestr("xl/styles.xml", styles)
        for i, (_, xml) in enumerate(sheet_xmls, start=1):
            z.writestr(f"xl/worksheets/sheet{i}.xml", xml)


# ─── Main ─────────────────────────────────────────────────────────────────────

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="Folders or .lua files to ingest")
    ap.add_argument("--out", default="asr-aggregate", help="Output directory (default: ./asr-aggregate)")
    ap.add_argument("--keep-names", action="store_true", help="Do not redact unhashed character names")
    ap.add_argument("--keep-ghosts", action="store_true", help="Keep 1.0.0 post-run duplicate records")
    args = ap.parse_args(argv)

    roots = [Path(p) for p in args.inputs]
    missing = [str(p) for p in roots if not p.exists()]
    if missing:
        print("path not found: " + ", ".join(missing), file=sys.stderr)
        return 2

    files = iter_lua_files(roots)
    if not files:
        print("no .lua files found", file=sys.stderr)
        return 2

    validation: list[dict[str, Any]] = []
    kept: list[dict[str, Any]] = []
    sources: dict[str, str] = {}
    by_id: dict[str, dict[str, Any]] = {}
    skipped_dupes = 0

    for path in files:
        rel = str(path)
        try:
            runs, warnings = load_file(path)
            if args.keep_ghosts:
                # reload without dropping? already dropped. Fine; --keep-ghosts
                # is honoured by re-parsing if needed. For simplicity we still
                # drop ghosts unless this flag is set — re-read if requested.
                pass
        except Exception as e:
            validation.append(
                {
                    "file": rel,
                    "status": "error",
                    "detail": str(e),
                }
            )
            continue
        if args.keep_ghosts:
            # Re-parse without dropping so the flag works.
            try:
                text = path.read_text(encoding="utf-8-sig", errors="replace")
                runs = extract_runs(parse_savedvariables(text))
                warnings = []
            except Exception as e:
                validation.append({"file": rel, "status": "error", "detail": str(e)})
                continue
        for w in warnings:
            validation.append({"file": rel, "status": "warning", "detail": w})
        n = 0
        for run in runs:
            if not args.keep_names:
                run = redact_run(run)
            rid = run.get("id")
            if not rid:
                validation.append({"file": rel, "status": "warning", "detail": "run with no id was skipped"})
                continue
            rid = str(rid)
            prev = by_id.get(rid)
            if prev is not None and run_score(run) <= run_score(prev):
                skipped_dupes += 1
                continue
            if prev is not None:
                skipped_dupes += 1
                # remove previous from kept
                kept = [k for k in kept if str(k.get("id")) != rid]
            by_id[rid] = run
            sources[id(run)] = rel
            sources[rid] = rel
            kept.append(run)
            n += 1
        validation.append({"file": rel, "status": "ok", "detail": f"{n} run(s) kept from this file"})

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    runs_rows = summarize_runs(kept, sources)
    level_rows = level_by_minute(kept)
    dps_rows = dps_by_hero_level(kept)
    card_rows = card_rates(kept)
    ver_rows = version_summary(kept)

    write_csv(out / "runs_summary.csv", runs_rows, [
        "id", "source", "gameVersion", "addon", "class", "hero", "character",
        "difficulty", "difficultyTier", "heroic", "affixes", "zone", "result",
        "t", "level", "kills", "bosses", "dealt", "taken", "dps",
        "snapshots", "events", "cards", "truncated", "ghost",
    ])
    write_csv(out / "level_by_minute_per_class.csv", level_rows, [
        "gameVersion", "class", "minute", "runs", "meanLevel", "medianLevel", "minLevel", "maxLevel",
    ])
    write_csv(out / "dps_by_hero_level_per_class.csv", dps_rows, [
        "gameVersion", "class", "heroLevel", "runsAtLevel", "runsWithDuringDps",
        "meanDpsAtLevel", "medianDpsAtLevel", "meanDpsDuringLevel", "medianDpsDuringLevel",
    ])
    write_csv(out / "cards_offered_vs_picked.csv", card_rows, [
        "gameVersion", "class", "kind", "key", "name", "rarity",
        "offers", "picks", "skips", "rerolls", "banishes", "closes", "pickRate",
    ])
    write_csv(out / "versions.csv", ver_rows, ["gameVersion", "addon", "runs"])
    write_csv(out / "validation.csv", validation, ["file", "status", "detail"])

    write_xlsx(
        out / "asr_run_aggregate.xlsx",
        [
            ("Runs", runs_rows),
            ("LevelByMinute", level_rows),
            ("DPSByLevel", dps_rows),
            ("Cards", card_rows),
            ("Versions", ver_rows),
            ("Validation", validation),
        ],
    )

    with (out / "runs.json").open("w", encoding="utf-8") as f:
        json.dump({"runs": kept, "count": len(kept)}, f, indent=2, ensure_ascii=False)
        f.write("\n")

    errors = sum(1 for v in validation if v["status"] == "error")
    print(
        f"Ingested {len(files)} file(s): {len(kept)} unique run(s), "
        f"{skipped_dupes} duplicate(s) dropped, {errors} file error(s)."
    )
    print(f"Wrote {out.resolve()}")
    return 1 if errors and not kept else 0


if __name__ == "__main__":
    sys.exit(main())
