#!/usr/bin/env python3
# <module id="scripts.grace7.regression_gate" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
#   <purpose>Run swift test with an evidence sink (AKP_EVIDENCE_DIR=.build/evidence/<stamp>) and then the full check, so the verdict comes from evidence in the log, not only from green tests.</purpose>
#   <context>Extra arguments go to swift test (e.g. --filter X). Exit 1 when the tests or the check fail.</context>
#   <changes>[v1.0.0 — ported from Datum (GRACE 7 reproduction), 2026-12-15]</changes>
# </module>
import os, subprocess, sys, time
from common import ROOT

if __name__ == "__main__":
    d = os.path.join(ROOT, ".build", "evidence", time.strftime("%Y%m%d-%H%M%S"))
    os.makedirs(d, exist_ok=True)
    t = subprocess.run(["swift", "test", *sys.argv[1:]], cwd=ROOT, env={**os.environ, "AKP_EVIDENCE_DIR": d})
    c = subprocess.run([sys.executable, os.path.join(ROOT, "scripts", "grace7", "check.py")], cwd=ROOT)
    print(f"regression_gate: swift test exit {t.returncode}, check exit {c.returncode}, evidence {d}")
    sys.exit(1 if (t.returncode or c.returncode) else 0)
