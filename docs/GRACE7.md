# GRACE 7 in AKP03 Dock

Ported on 2026-12-15 from Datum (`~/Documents/datum`, `docs/GRACE7.md`), which reproduces the GRACE 7
principles of Vladimir Ivanov (channel AI Projects, t.me/turboproject; article vk.ru/@turboplanner-grace-7). His
code is closed: the tools here are Datum's own implementation of the published ideas, with paths adapted.

## The chain

**requirement → expectation → invariant in a module header → code → evidence record in the log**

- `grace7/codes.xml` — requirement registry: `REQ-…` (requirements) and `DEC-…` (decisions), each with a domain, a
  status and a `source` saying where it came from (a test, a bug, a decision by Maksim).
- `grace7/expectations.xml` — what must be shown and how:
  - `proved` — needs passing evidence records from the test run;
  - `planned` — covered by tests today, but no evidence point yet;
  - `manual` — checked by hand or on hardware; evidence is optional.
- `grace7/domains.xml`, `grace7/layers.xml` — classifiers for module headers.
- `grace7/agents_map.xml` — folders that get a generated `AGENTS.md`. Those files are generated: edit the headers,
  not the map.

## Module header

Every file in `Sources/` starts with one XML header in `//` comments: id, version, domain, layer, purpose, context
(what does not follow from the code), a map of the public declarations (top-level types for the `App` and `CLI`
executables), and one-line invariants:

```
//   <invariant id="INV-PROF-BACKUP-1" checks="REQ-PROF-BACKUP" accepts="EXP-PROF-BACKUP" proof="profile.backup" logs="evidence"/>
```

When you change a file, bump `version`, add a line to `<changes>`, and keep `<map>` in step with the public
declarations.

## Evidence

`HID.Evidence.emit(event, module:, inv:, req:, exp:, verdict:, data:, human:)` appends one JSON line to the sink.
It lives in `HID`, the lowest module, so that both `HID` and `Core` can emit.

- **No sink means nothing is written, at almost no cost.** Some proof points sit on the render path. The dither
  check scans pixels only while a sink is set.
- **Sink sources:**
  - `AKP_EVIDENCE_DIR` — set by `scripts/grace7/regression_gate.py` for tests, or by you for a hardware run;
  - `Evidence.configure(file:)` in code.
- **Verdicts:** the last record of an expectation decides its verdict.

## Tools

`scripts/grace7/` contains plain Python 3 copied from Datum: `header_lint.py`, `expectations.py`, `chain.py`,
`agents_map.py`, `check.py` and `regression_gate.py`. The finding codes are listed in Datum's `docs/GRACE7.md`.

Release gate:

```bash
python3 scripts/grace7/regression_gate.py && swift build -c release
```

**Hardware run.** Device lifecycle cannot be tested without the deck. Launch the built app with a sink, then
plug, unplug and replug the deck, and sleep and wake the Mac:

```bash
open -n --env AKP_EVIDENCE_DIR="$PWD/.build/evidence-hardware/$(date +%Y%m%d-%H%M%S)" "dist/AKP03 Dock.app"
```

Each restore must leave a passing `device.restored` record, and each disconnect a `device.disconnect-cleared`
record. Then run `python3 scripts/grace7/expectations.py .build/evidence-hardware/…`.

## Status on 2026-12-15

- **35 requirements and 2 decisions; the gate runs 47 tests.** Hardware run of 2026-12-15: 2043 records, all
  passing (see `AUDIT.md` § 7).
- **16 proved**, all passing in the gate. This now includes the idle-sleep wake press (`key.wake-swallowed`). This includes long press (`key.trigger`, from `testLongPressTiming`).
  `device.restored` also passed on the real deck: one plug-in, 60 `render.cell` and 3 `render.dither` records,
  no failures.
- **14 planned:** covered by tests, but with no evidence points yet — protocol framing, encoder map, centering,
  overlays, widgets, GIF timing, face layout, round-trips, OBS auth, badges, last page, render threading,
  preview fingerprint, inspector identity.
- **5 manual:** restore on connect/wake and sleep (both have evidence points and passed on hardware),
  Accessibility banner, OBS quiet mode, configurator CPU.
- **Configurator logic lives in `Core.ViewIdentity`** so it can be tested: the preview fingerprint and the
  inspector identity, where the two October bugs were. Both tests were checked against the bugs. Removing the
  sorted-keys fix makes the fingerprint test fail, and removing the timer cancel on release makes the long-press
  test fail.

What the port surfaced and fixed is listed in `AUDIT.md` § 6.
