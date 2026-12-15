#!/usr/bin/env python3
# <module id="scripts.grace7.header_lint" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>GRACE 7 header linter: the module header must match the code and the registries (classifiers, map of declarations, invariant anchors), and no legacy START/END markup may remain.</purpose>
#   <context>Finding codes H01–H18 are listed in docs/GRACE7.md. Library modules map their public declarations; executables (App, CLI) map their top-level types. Exit 1 on any finding.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import os, re, sys
from common import *

EXECUTABLES = ("Sources/App/", "Sources/CLI/")
PUB_TYPE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*public\s+(?:final\s+|indirect\s+)?(?:struct|class|enum|actor|protocol)\s+(\w+)")
PUB_FUNC = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*public\s+(?:static\s+|nonisolated\s+|mutating\s+|override\s+|final\s+)*func\s+(\w+)")
TOP_TYPE = re.compile(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:public\s+|private\s+|fileprivate\s+|internal\s+|final\s+)*(?:struct|class|enum|actor|protocol)\s+(\w+)")

def all_code_text():
    import glob
    parts = []
    for f in glob.glob(os.path.join(ROOT, "Sources", "**", "*.swift"), recursive=True) + glob.glob(os.path.join(ROOT, "Tests", "**", "*.swift"), recursive=True):
        parts.append(open(f, encoding="utf-8").read())
    return "\n".join(parts)

def lint(paths=None):
    everything = all_code_text()
    doms = classifiers("domains.xml", "domain"); lays = classifiers("layers.xml", "layer")
    cds = codes(); exps = expectations()
    findings = []; ids = {}; invs = {}
    for f in (paths or production_files()):
        h, err, n, lines = read_header(f)
        def add(code, msg): findings.append((f, code, msg))
        if h is None:
            add("H01" if err.startswith("no") else "H02", err); continue
        body = "\n".join(lines[n:])
        in_str = False
        for i, l in enumerate(lines):
            if l.count('"""') % 2 == 1: in_str = not in_str
            if not in_str and re.match(r"\s*//\s*(START|END)_(CONTRACT|BLOCK_|MODULE_CONTRACT|MODULE_MAP|CHANGE_SUMMARY)|\s*// helper ", l):
                add("H14", f"legacy markup at line {i + 1}: {l.strip()[:60]}"); break
        mid = h.get("id")
        if not mid: add("H03", "module id missing")
        elif mid in ids: add("H03", f"module id {mid} also used in {ids[mid]}")
        else: ids[mid] = f
        if not h.get("version"): add("H15", "version attribute missing")
        if h.get("domain") not in doms: add("H04", f"domain {h.get('domain')!r} not in grace7/domains.xml")
        if h.get("layer") not in lays: add("H05", f"layer {h.get('layer')!r} not in grace7/layers.xml")
        if not (h.findtext("purpose") or "").strip(): add("H06", "purpose is empty")
        mapped = []
        for s in (x.get("name") for x in h.iter("symbol")):
            for part in re.split(r"\s*[/,]\s*", re.sub(r"\(.*?\)", "", s)):
                if part: mapped.append(part.strip())
        for s in mapped:
            last = s.split(".")[-1].strip()
            if last and not re.search(r"\b" + re.escape(last) + r"\b", body): add("H07", f"map symbol {s} not found in the code")
        if f.startswith(EXECUTABLES):
            decl = [m.group(1) for l in lines[n:] if (m := TOP_TYPE.match(l))]
        else:
            decl = [m.group(1) for l in lines[n:] if (m := PUB_TYPE.match(l))] + [m.group(1) for l in lines[n:] if (m := PUB_FUNC.match(l))]
        for d in sorted(set(decl)):
            if not any(s == d or s.endswith("." + d) or s.startswith(d + ".") for s in mapped):
                add("H08", f"declaration {d} is not in the map")
        names = [x.get("name") for x in h.iter("symbol")]
        if len(set(names)) != len(names): add("H16", "duplicate symbols in the map")
        for inv in h.iter("invariant"):
            iid = inv.get("id")
            for a in ("id", "checks", "accepts", "proof"):
                if not inv.get(a): add("H09", f"invariant {iid or '?'} has no {a}")
            if iid:
                if iid in invs: add("H10", f"invariant {iid} also declared in {invs[iid]}")
                invs[iid] = f
            req, exp = inv.get("checks"), inv.get("accepts")
            if req and req not in cds: add("H11", f"invariant {iid}: requirement {req} not in grace7/codes.xml")
            if exp and exp not in exps: add("H12", f"invariant {iid}: expectation {exp} not in grace7/expectations.xml")
            if exp in exps and req and exps[exp].get("req") != req: add("H13", f"invariant {iid}: {exp} belongs to {exps[exp].get('req')}, not {req}")
            if exp in exps and inv.get("proof"):
                ev = exps[exp].find("evidence")
                if ev is not None and ev.get("event") != inv.get("proof"): add("H17", f"invariant {iid}: proof {inv.get('proof')} differs from {exp} event {ev.get('event')}")
                if ev is not None and exps[exp].get("kind") == "proved" and f'"{inv.get("proof")}"' not in everything:
                    add("H18", f"invariant {iid}: proof event {inv.get('proof')} is never emitted anywhere in Sources or Tests")
    return findings

if __name__ == "__main__":
    fs = lint(sys.argv[1:] or None)
    for f, c, m in fs: print(f"{c} {f}: {m}")
    files = len(set(f for f, _, _ in fs))
    print(f"header_lint: {len(fs)} findings in {files} files ({len(production_files())} production files)")
    sys.exit(1 if fs else 0)
