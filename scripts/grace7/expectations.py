#!/usr/bin/env python3
# <module id="scripts.grace7.expectations" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>Promise versus proof: every expectation of kind proved needs at least min_records passing evidence records of its event, and the last record (highest seq) must pass.</purpose>
#   <context>Reads the newest .build/evidence run unless a folder/file is given. Kinds manual, external, planned, deprecated are reported but not required.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import sys
from common import *

def verdicts(path=None):
    recs, src = evidence(path)
    out = {}
    for eid, e in expectations().items():
        kind = e.get("kind"); ev = e.find("evidence")
        if kind != "proved" or ev is None: out[eid] = (kind or "?", "not required", 0); continue
        rs = sorted([r for r in recs if r.get("exp") == eid and r.get("event") == ev.get("event")], key=lambda r: (r.get("run", ""), r.get("seq", 0)))
        need = int(ev.get("min_records", "1")); ok = sum(1 for r in rs if r.get("verdict") == "pass")
        if not rs: st = "no evidence"
        elif rs[-1].get("verdict") != "pass": st = "failing (last record)"
        elif ok < need: st = f"too few records ({ok}/{need})"
        else: st = "ok"
        out[eid] = (kind, st, len(rs))
    return out, src

if __name__ == "__main__":
    v, src = verdicts(sys.argv[1] if len(sys.argv) > 1 else None)
    bad = 0
    for eid, (kind, st, n) in sorted(v.items()):
        if kind == "proved" and st != "ok": bad += 1
        print(f"{st:24s} {eid} ({kind}, {n} records)")
    print(f"expectations: {bad} proved expectations without valid evidence; evidence from {src}")
    sys.exit(1 if bad else 0)
