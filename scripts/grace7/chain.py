#!/usr/bin/env python3
# <module id="scripts.grace7.chain" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>Requirement chain: requirement -> expectation -> invariant in a module header -> evidence. Every accepted requirement must reach state ok.</purpose>
#   <context>States: ok, no-expectation, no-invariant, no-evidence, failing. A requirement whose expectations are all manual/external is ok once an invariant or an expectation names it. Planned and external requirements are listed, not required.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import sys
from common import *
from expectations import verdicts

def chain(path=None):
    cds = codes(); exps = expectations(); v, src = verdicts(path)
    invs = {}
    for f, (h, _) in headers().items():
        if h is None: continue
        for inv in h.iter("invariant"): invs.setdefault(inv.get("checks"), []).append((inv.get("id"), f))
    rows = []
    for cid, c in cds.items():
        if c.get("kind") != "req": continue
        es = [eid for eid, e in exps.items() if e.get("req") == cid]
        proved = [eid for eid in es if exps[eid].get("kind") == "proved"]
        if c.get("status") != "accepted": st = c.get("status")
        elif not es: st = "no-expectation"
        elif proved and cid not in invs: st = "no-invariant"
        elif any(v[e][1] == "no evidence" for e in proved): st = "no-evidence"
        elif any(v[e][1] != "ok" for e in proved): st = "failing"
        else: st = "ok"
        rows.append((cid, st, es, invs.get(cid, [])))
    return rows, src

if __name__ == "__main__":
    rows, src = chain(sys.argv[1] if len(sys.argv) > 1 else None)
    bad = [r for r in rows if r[1] not in ("ok", "planned", "external")]
    for cid, st, es, iv in rows: print(f"{st:15s} {cid}  exp={','.join(es) or '-'}  inv={','.join(i for i, _ in iv) or '-'}")
    print(f"chain: {len(rows)} requirements, {len(bad)} not ok; evidence from {src}")
    sys.exit(1 if bad else 0)
