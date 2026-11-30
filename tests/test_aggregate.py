#!/usr/bin/env python3
"""Smoke test the aggregator against the bundled synthetic fixtures."""
from __future__ import annotations

import csv
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import aggregate_runlogs  # noqa: E402

FIXTURES = Path(__file__).resolve().parent / "fixtures"


def main() -> int:
    out = Path(tempfile.mkdtemp(prefix="asr-agg-test-"))
    rc = aggregate_runlogs.main([str(FIXTURES), "--out", str(out)])
    if rc not in (0, 1):
        print(f"aggregator exited {rc}", file=sys.stderr)
        return 1
    runs = list(csv.DictReader((out / "runs_summary.csv").open(encoding="utf-8")))
    ids = {r["id"] for r in runs}
    assert "azs:rSYN001" in ids, ids
    assert "azs:rSYN002" in ids, ids
    assert "azs:rSYN003" in ids, ids
    syn001 = next(r for r in runs if r["id"] == "azs:rSYN001")
    assert syn001["gameVersion"] == "0.8.5"
    assert syn001["addon"] == "1.2.0"
    assert syn001["result"] == "victory"
    assert syn001["level"] == "10"
    assert "Testpal" not in (out / "runs_summary.csv").read_text(encoding="utf-8")
    cards = list(csv.DictReader((out / "cards_offered_vs_picked.csv").open(encoding="utf-8")))
    shock = next(c for c in cards if c["key"] == "holy_shock")
    assert shock["picks"] == "1" and shock["offers"] == "1"
    val = list(csv.DictReader((out / "validation.csv").open(encoding="utf-8")))
    assert any(v["status"] == "error" for v in val), "malformed file should be flagged"
    assert (out / "asr_run_aggregate.xlsx").exists()
    print(f"OK — {len(runs)} unique synthetic run(s), output in {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
