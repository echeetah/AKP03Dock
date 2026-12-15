#!/usr/bin/env python3
# <module id="scripts.grace7.check" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>All GRACE 7 checks in one run: header_lint, registry integrity, chain (with the newest evidence), AGENTS.md freshness.</purpose>
#   <context>Modes: default = static checks + chain on existing evidence; --static skips the chain (before tests have produced evidence). Exit 1 when any part fails.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import sys
from common import *
import header_lint, chain, agents_map

def registry_findings():
    out = []; cds = codes(); exps = expectations(); doms = classifiers("domains.xml", "domain")
    for cid, c in cds.items():
        if c.get("kind") not in ("req", "spec", "decision"): out.append(f"R01 {cid}: kind {c.get('kind')!r}")
        if c.get("status") not in ("accepted", "planned", "external", "deprecated"): out.append(f"R02 {cid}: status {c.get('status')!r}")
        if not c.get("source"): out.append(f"R03 {cid}: no source")
        if c.get("domain") not in doms: out.append(f"R04 {cid}: domain {c.get('domain')!r}")
        if not (c.text or "").strip(): out.append(f"R05 {cid}: empty text")
    for eid, e in exps.items():
        if e.get("req") not in cds: out.append(f"R06 {eid}: requirement {e.get('req')} unknown")
        if e.get("kind") not in ("proved", "manual", "external", "planned", "deprecated"): out.append(f"R07 {eid}: kind {e.get('kind')!r}")
        if not (e.findtext("statement") or "").strip(): out.append(f"R08 {eid}: no statement")
        if e.get("kind") == "proved" and (e.find("evidence") is None or not e.find("evidence").get("event")): out.append(f"R09 {eid}: proved without an evidence event")
    return out

if __name__ == "__main__":
    static = "--static" in sys.argv
    hl = header_lint.lint(); rg = registry_findings(); stale = agents_map.run(check=True)
    rows, src = ([], None) if static else chain.chain()
    bad = [r for r in rows if r[1] not in ("ok", "planned", "external")]
    for f, c, m in hl[:40]: print(f"{c} {f}: {m}")
    for r in rg[:40]: print(r)
    for cid, st, _, _ in bad[:40]: print(f"C {cid}: {st}")
    print(f"check: header_lint {len(hl)}, registry {len(rg)}, agents_map stale {len(stale)}, chain not ok {len(bad)}" + ("" if static else f" (evidence {src})"))
    sys.exit(1 if (hl or rg or stale or bad) else 0)
