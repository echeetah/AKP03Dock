# <module id="scripts.grace7.common" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>Shared readers for the GRACE 7 tools: module headers in source files, registries (codes, expectations, classifiers) and evidence JSONL.</purpose>
#   <context>Header = the leading comment lines from "<module" to "</module>" with the comment prefix stripped; it must be well-formed XML. Evidence is read from the newest run folder under .build/evidence unless a path is given.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import glob, json, os, re
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
REG = os.path.join(ROOT, "grace7")
LEGACY = ("START_CONTRACT", "START_BLOCK_", "START_MODULE_CONTRACT", "START_MODULE_MAP", "// helper ")

def production_files():
    out = []
    for f in sorted(glob.glob(os.path.join(ROOT, "Sources", "**", "*.swift"), recursive=True)):
        out.append(os.path.relpath(f, ROOT))
    return out

def read_header(path):
    """(xml element or None, error or None, header line count, all lines)."""
    lines = open(os.path.join(ROOT, path), encoding="utf-8").read().split("\n")
    pre = "# " if path.endswith(".py") else "// "
    start = next((i for i, l in enumerate(lines[:5]) if l.strip().startswith(pre.strip() + " <module") or l.strip().startswith(pre.strip() + "<module")), None)
    if start is None: return None, "no <module> header in the first lines", 0, lines
    end = next((i for i in range(start, min(len(lines), start + 400)) if "</module>" in lines[i]), None)
    if end is None: return None, "header has no </module>", 0, lines
    text = "\n".join(l.strip()[len(pre.strip()):] for l in lines[start:end + 1])
    try:
        return ET.fromstring(text), None, end + 1, lines
    except ET.ParseError as e:
        return None, f"header is not well-formed XML: {e}", end + 1, lines

def load_xml(name):
    p = os.path.join(REG, name)
    return ET.parse(p).getroot() if os.path.exists(p) else None

def classifiers(name, tag):
    r = load_xml(name)
    return {e.get("id") for e in r.iter(tag)} if r is not None else set()

def codes():
    r = load_xml("codes.xml")
    return {e.get("id"): e for e in r.iter("code")} if r is not None else {}

def expectations():
    r = load_xml("expectations.xml")
    return {e.get("id"): e for e in r.iter("expectation")} if r is not None else {}

def evidence(path=None):
    """All records of the newest evidence run folder (or the given folder/file)."""
    if path is None:
        runs = sorted(glob.glob(os.path.join(ROOT, ".build", "evidence", "*")), key=os.path.getmtime)
        if not runs: return [], None
        path = runs[-1]
    files = [path] if os.path.isfile(path) else glob.glob(os.path.join(path, "*.jsonl"))
    recs = []
    for f in files:
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                try: recs.append(json.loads(line))
                except json.JSONDecodeError: pass
    return recs, path

def headers():
    """{path: (element, error)} for every production file."""
    out = {}
    for f in production_files():
        h, err, _, _ = read_header(f)
        out[f] = (h, err)
    return out
