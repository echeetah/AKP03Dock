# Pre-release audit — AKP03 Dock

Audited 2026-12-15 on macOS 27.2 (Apple Silicon), before open-sourcing on GitHub.
Nothing was pushed, published or deleted during the audit. The bundle script was run with
`NO_INSTALL=1`, so the installed copy in `/Applications` was left as it was.

## Verdict

**Ready to publish once the items under "Must do before publishing" are handled.**
No secrets, vendor binaries or copied vendor code are in the repository or in its history. The
build is clean, every test passes, and the running app shows no leaks and low idle CPU. What
remains is housekeeping: scratch files, an author email, two wording changes about
reverse-engineering, and the files GitHub expects (README, LICENSE, release notes).

---

## 1. Build and tests

| Check | Result |
|---|---|
| `swift build` (debug) | ✅ Build complete, 0 errors |
| `swift build -c release` (clean, into a fresh build path) | ✅ Build complete, **0 warnings** |
| `scripts/build_app_bundle.sh` (`NO_INSTALL=1`) | ✅ exit 0, bundle staged in `dist/`, signed |
| `swift test` | ✅ **36 / 36 passed**, 0 failures |

`swift test` prints `[ProfileManager] Skipping unreadable profile …`. That is not a failure:
`testCorruptProfileFileIsSkipped` writes a corrupt profile on purpose and checks that it is skipped.

## 2. Stability

**Crash-prone constructs in `Sources/`**

| Construct | Count | Notes |
|---|---|---|
| `fatalError` / `precondition` | 0 | |
| `try!` | 0 | |
| `as!` | 1 | `OBSClient.swift:214`, casting a dictionary built as a literal two lines above. Cannot fail. Could be rewritten without the cast, but it is not a bug. |
| Force-unwrap `!.` | 2 | `baseAddress!` inside `withUnsafe…BufferPointer` on non-empty buffers (`AKP03Protocol.swift:153`, `AKP03HIDDriver.swift:400`). Safe in practice. |
| Array indexing | — | Checked: `NowPlayingProvider` guards `lines.count >= 3` before `lines[1]`; layout indices are constants. |

**Error handling.** A corrupt profile file is skipped, not fatal, and there is a test for it.
Profile saves write a timestamped backup first. OBS connection errors go to a capped reconnect
backoff (2/5/10/15 s), and that only starts once the user has configured OBS.

**Device reconnect.** `AKP03HIDDriver` registers `IOHIDManager` device-matching and
device-removal callbacks, which drive `onDeviceConnected` / `onDeviceDisconnected` in
`DockController`. ⚠️ Checked by reading the code only. The deck was not physically unplugged
and re-plugged during this audit — do that once by hand before a release.

**Sleep / wake.** `StatusMonitor` observes `NSWorkspace.willSleep`, `didWake` and
`screensDidSleep` and forwards them to the controller, which blanks the deck and repaints it on
wake. Also checked by reading the code only, not by a real sleep cycle.

**Memory.** `leaks` on the running app (PID 688, up 4 h 15 min):
`77255 nodes malloced for 22938 KB` — **0 leaks, 0 bytes leaked.** RSS steady at ~89 MB.

**CPU at idle**, installed app with the configurator closed and three live widgets on the
active page:

| Measure | Value |
|---|---|
| `ps` sampled every 3 s for 30 s | **1.2 % average** (0.6–1.9 %) |
| Total CPU time over 4 h 15 min of uptime | 3 min 30 s ≈ **1.4 %** |
| Configurator window open (measured earlier) | ~1–4 % |

Most of that idle cost is the once-a-second widget redraw sent to the hardware. A page with no
live widgets costs less.

## 3. What must not go public

**Clean:**
- **No API keys, tokens or private keys** anywhere in the full git history (88 commits, 36 070
  patch lines scanned for `api_key`, `token`, `secret`, `password`, `sk-…`, `ghp_…`, `AKIA…`,
  `BEGIN … PRIVATE KEY`). The `password` and `secret` hits are the OBS WebSocket auth code.
  The OBS password itself is stored in the Keychain, never in a file. `supersecret` is a value
  in a unit test.
- **No personal paths.** The only `/Users/…` is the example `"/Users/me/a.gif"` in a comment.
  The signing identity and its email are not stored in the repo: the script detects the
  identity at build time.
- **No vendor binaries.** `Stream-Dock-AJAZZ-Installer_Mac_global.pkg` (910 MB) sits in the
  working folder but is in `.gitignore` and has **never been committed**. No blob larger than
  500 KB exists in the history.
- **No copied vendor code.** The protocol is written from scratch. Its byte constants
  (`CRT`, `LIG`, `CONNECT`, `ACK OK`…) are interoperability facts, also published by the
  independent `ajazz-sdk`.
- **No user data.** Profiles live in `~/Library/Application Support/AKP03Dock`, outside the
  repo. `presets/DaVinci Resolve.json` contains only key mappings and public bundle IDs.

**Must fix:**

1. ✅ **Author email in every commit.** The development history carries the author's personal
   email address, so it is not published. The public repository starts from one "Initial
   release" commit made from the tracked files, authored with a GitHub noreply address.
2. ✅ **Scratch files from the first days** (two test JPEGs, a Python generator, five HID
   experiments) — removed with `git rm` on 2026-12-15. None were referenced anywhere.
3. ✅ **Wording about how the key size was found.** Four places (ROADMAP, ARCHITECTURE,
   ImageRenderer, DeviceTypes) named an internal function of the vendor's app. They now cite
   the hardware measurement (`akp03-cli --diagnose-size`) and the independent `ajazz-sdk`.
   Reverse engineering for interoperability is generally allowed (EU Software Directive art. 6,
   US DMCA §1201(f)); naming vendor internals gained nothing.

**Consider:**
- `docs/design/` (probes, dither sheets, icon studies — ~3 MB) is design history, not product.
  Keep it if it reads as process, or move it out of the public repo. It also has Russian notes in
  `probe-01.html`.
- Product names in text (AJAZZ, Mirabox, DaVinci Resolve, OBS, NVIDIA) are used descriptively,
  which is fine. The README says "Not affiliated with AJAZZ or Mirabox."

## 4. What GitHub needs

| Item | Status | To do |
|---|---|---|
| **README.md** | ✅ added 2026-12-15 | What it is; supported models (AKP03 / AKP03E / AKP03R); screenshots (window, menu bar panel, Setup); install; build from source; permissions; known limits; "not affiliated". Screenshots can be generated with `.build/debug/AKP03DockApp --render-window <png> [--sheet obs\|symbols\|setup\|menubar]` and `--render-mockup <png>`. |
| **LICENSE** | ✅ added 2026-12-15 (MIT) | MIT, "Copyright (c) 2026 <name>". The bundled fonts stay under the **SIL OFL** — keep `Resources/Fonts/*-OFL.txt` and say so in the README. |
| **.gitignore** | ✅ `AKP03Dock/.gitignore` added 2026-12-15 | Covers `.DS_Store`, `.build/`, `.swiftpm/`, `dist/`, `*.xcuserstate` and the vendor `.pkg`. If the public repo root becomes `AKP03Dock/`, copy it there and drop the `AKP03Dock/` prefix. Add `*.app`, `*.dmg`, `*.zip`. |
| **Release build** | ⚠️ arm64 only | `build_app_bundle.sh` already builds release by default. The binary is `arm64` only, so Intel Macs can't run it. For a release, build universal (`--arch arm64 --arch x86_64`) or say "Apple Silicon only". Ship the `.app` zipped (`ditto -c -k --keepParent`) or as a `.dmg` on GitHub Releases. |
| **Signing / Gatekeeper notes** | ⚠️ needed | See below. |
| Contributing / issue template | optional | A bug template asking for model + firmware (shown in the window header) would save time: the protocol depends on the firmware. |
| CI | optional | A GitHub Action on `macos-latest` running `swift build` + `swift test`. The tests need no hardware. |

**Gatekeeper.** The script signs with the first identity it finds, today an
*Apple Development* certificate. That certificate is only for development: other Macs will treat
the download as coming from an unidentified developer. On a Mac without any certificate the
script falls back to ad-hoc signing. Two options:

- **Proper:** a Developer ID Application certificate (Apple Developer Program, $99/yr), then
  `notarytool submit` + `stapler staple`. Users open the app with no warning.
- **Free:** ship it unsigned/ad-hoc and document it in the README:
  > macOS will say the app "cannot be opened because Apple cannot check it for malicious
  > software". Open it once with **right-click → Open**, or go to **System Settings → Privacy &
  > Security → Open Anyway**. Or run `xattr -dr com.apple.quarantine "/Applications/AKP03 Dock.app"`.

Also explain **Accessibility**: the app needs it to send keyboard shortcuts. With ad-hoc
signing, macOS ties that permission to the exact build, so every update has to be approved
again. With a stable certificate it carries over (`build_app_bundle.sh` explains why).

## 5. Bundle size

`dist/AKP03 Dock.app` — **4.5 MB** (4 636 KB):

| Part | Size |
|---|---|
| `Contents/MacOS/AKP03DockApp` (arm64, release) | 3.7 MB |
| `Resources/Doto.ttf` | 448 KB |
| `Resources/JetBrainsMono.ttf` | 184 KB |
| `Resources/AppIcon.icns` | 152 KB |
| licences, Info.plist | < 10 KB |

A universal binary would roughly double the executable, to about 8 MB total. Zipped for a
release it should be around 2 MB.

---

## 6. GRACE 7 pass (2026-12-15)

Ported GRACE 7 from Datum: the registries in `grace7/`, the checkers in `scripts/grace7/`, `HID.Evidence`, an XML
header in all 40 source files, and generated `AGENTS.md` maps. Rules and status are in
[docs/GRACE7.md](docs/GRACE7.md).

Writing a requirement for each thing the app promises, then trying to prove it, surfaced the following.

### Fixed

| # | Weak spot | Effect | Fix and proof |
|---|---|---|---|
| G1 | **Tests wrote into the user's real profile folder.** `ProfileManager()` always used `~/Library/Application Support/AKP03Dock/Profiles`; three tests created, overwrote and deleted profiles there, and one dropped a corrupt file. | A crash mid-test would leave junk, or a half-deleted profile, among the user's own. Backup pruning ran on the real `Backups/`. | `ProfileManager(directory:)`; tests use a temporary folder (`scratchProfiles()`). Decision `DEC-TESTS-ISOLATED`. The real folder was checked after the run and is untouched. |
| G2 | **An armed long press survived a disconnect.** Pulling the cable while holding a key with a long press never delivered the release, and the timer was not cancelled. | The hold action ran 0.5 s later for a press nobody finished. | `DockController.deviceDidDisconnect()` cancels every long-press timer. `REQ-LIFE-DISCONNECT-CLEAN`, `device.disconnect-cleared`, `testDisconnectCancelsAPendingLongPress`. |
| G3 | **Deleting a page left page links pointing at the wrong page.** Switch-page and open-folder actions keep page numbers, and nothing renumbered them. | After deleting page 2 of 3, "go to page 3" went nowhere and "go to page 2" landed on the old page 3. Also inside multi-actions and long presses. | `remapPageReferences`: links past the deleted page shift down, links to it become no action. `REQ-PROF-PAGE-REFS`, `page.references-remapped`, `testDeletingAPageRemapsPageLinks`. |
| G4 | **Deleting a profile left no backup.** Backups were made only when a profile was overwritten. | A mistaken delete could not be recovered. | Backup before delete. `REQ-PROF-BACKUP`, `testDeletingAProfileKeepsABackup`. |
| G5 | **A profile with no pages, or with a current page past the end, loaded "fine".** | Blank deck, no error anywhere. Possible with hand-edited or older files. | Repaired on load. `REQ-PROF-LOAD-VALID`, `profile.normalised`, `testLoadingRepairsAProfileThatPointsAtNoPage`. |
| G6 | Unknown input codes from other firmware or models were dropped with no trace. | Hard to diagnose "this key does nothing" reports. | Now recorded. `REQ-HID-UNKNOWN-INPUT`, `hid.unknown-code`, `testUnknownInputCodeIsIgnored`. |

### Proved by evidence

- **Gate:** `python3 scripts/grace7/regression_gate.py` runs 43 tests (36 before). All 14 proved expectations have
  passing records, 69 records in total, none failing. `check.py` reports header_lint 0, registry 0, AGENTS.md
  stale 0, chain not ok 0.
- **Real deck:** the new build, launched with a sink, left 67 records, all passing:
  - `device.restored` on connect — the deck was initialised, cleared and repainted at brightness 100;
  - 60 × `render.cell`, all at the 60 px cell size;
  - 3 × `render.dither`, palette only;
  - both of your profiles loaded with no repairs needed.

### Closed in the follow-up (same day)

- **Configurator logic is now tested.** The preview fingerprint and the inspector identity moved from the App
  target into `Core.ViewIdentity`, and the views call it. `testPreviewFingerprintIsStableAndChangesWithTheConfig`
  and `testInspectorIdentityFollowsControlProfileAndPage` cover them. Checked against the bug: with the
  sorted-keys fix removed, the fingerprint test fails.
- **Long press is proved.** Every key event records which action it ran (`key.trigger`).
  `testLongPressTiming` checks three cases:
  - short press → primary action on release, once;
  - hold past 0.5 s → long action, then nothing on release;
  - no long press bound → action on press.

  Checked against a bug: with the timer cancel on release removed, the test fails (`["release", "hold"]`).
- Gate: 46 tests; 35 requirements, 15 proved (all passing), 14 planned, 6 manual.

### Still weak (no evidence, decide what to do)
- **Hardware lifecycle** still needs one manual run with a sink: unplug and replug, Mac sleep and wake, idle sleep
  plus a wake press (`REQ-LIFE-RESTORE`, `REQ-LIFE-SLEEP`, `REQ-LIFE-IDLE-WAKE-PRESS`). The command is in
  docs/GRACE7.md.
- **14 planned expectations** are covered by tests but emit no evidence. Turn them into proved ones when their
  module is next touched.

## 7. Hardware run (2026-12-15)

The installed app ran with `AKP_EVIDENCE_DIR` on the real AKP03E while the cable was pulled with a key held, the
Mac was put to sleep, and the deck went into idle sleep. 2043 evidence records, **all passing**.

| Check | Result |
|---|---|
| Pull the cable with a key held | Each disconnect cleaned up. On reconnect the held key was dropped (`held_before: 1`) and the page came back. The connector bounces: one pull gives 2–3 disconnect/reconnect pairs within a second, all handled. |
| Mac sleep and wake | The deck blanked on sleep and was restored with the active page and brightness on wake. |
| Idle sleep, then a key press | After 4.5 minutes of idle sleep the first press woke the deck and ran no action. |
| Key presses after the wake | Normal: the waking key's next presses all ran their action. |

**Found and fixed during the run**
- **The release of a waking press ran the key's action.** A press that woke the deck was swallowed, but its
  release was not: the wake usually finishes before the key comes up, and on a key with a long press that release
  ran the primary action. It is now swallowed too. `testWakingPressRunsNoAction` covers it and fails without the
  fix. On hardware, a 6 s hold after a wake left two `key.wake-swallowed` records and no action.
- **Two restores per wake.** macOS sends a system wake and a screens wake about a second apart, and each
  re-initialised and repainted the deck. A wake now runs only for a sleeping deck and never twice at once.
  Re-run on hardware: one `device.restored` per wake.

**Observed, not fixed**
- Once, the release of a waking press never arrived from the device. Key state did not stick: the next two
  presses of that key ran normally. The cause is not visible in the log.
- In the first attempt a press did not wake a deck that had been asleep for about 3 minutes; the cable was
  re-plugged instead. It could not be reproduced: after 4.5 minutes of sleep the first press woke it. The press
  most likely coincided with the cable being pulled.

New requirements: `REQ-LIFE-SLEEP` gets evidence (`device.slept`), and `REQ-LIFE-IDLE-WAKE-PRESS` is now proved
(`key.wake-swallowed`). Gate: 47 tests, 0 failing.

## 8. Hardware run, 0.2.0 (2026-12-15)

The installed app ran with the evidence log and with **raw input reports logged** (`hid.raw`, diagnostics only).
About 45 000 records across four runs, none failing.

**Found and fixed**
- **The deck reports the key state in byte 10** (`01` down, `00` up); the app used to guess by alternation.
  Raw reports also showed that **a sleeping deck drops the press and sends only the release**. That release
  became a "press"; the next real press was then read as a "release", and its release fired the action —
  the "lost release" observed in § 7 was in fact a lost press. The pairer now trusts byte 10 once it has seen a
  `01`. `testStateByteKeepsPairingRightAfterAPressLostInSleep` covers it and fails without the fix. On hardware,
  after a wake the next press ran its action on press, as it should.
- **A stale "this key woke the deck" mark** could swallow a later real release (on a long-press key, the end
  of a short press). It is now cleared by a release during sleep or by a fresh press.
  `testWakeMarkDoesNotOutliveTheWake` covers it.
- **Volume readout on outputs without a software volume** (the Audient iD4 here): the knob used to show
  nothing; the key now says `VOL · FIXED` with the device name. Seen on hardware.

**Verified**
- The knob volume readout: mute and level shown on the top-right key and restored after 1.5 s.
- Long press on hardware: hold → long action, release after the hold → nothing, short press → action on
  release.

## 9. Hardware run, 0.3.0 (2026-12-22)

**Found and fixed**
- **The inspector bound "hold = A" to every key it edited** (since the long press was added, in all
  releases up to 0.2.1). An unset long press loaded as "Hotkey, key code 0" and the next change saved it, so the
  key acted on release and typed "a" when held. New sub-actions now start as None. Profiles edited with older
  versions keep the stray binding until it is set to None in the inspector (Long Press → None).

**Verified on an AKP03E**
- Tap, double tap and hold on one key; toggle with a changing icon; typed text; two quick presses of a
  multi-action run one after the other; a failing command is reported.
- Knob modes: all four steps, readable on the key, and turning follows the mode.
- Allow Untested Models: three driver restarts, the deck back at once and a key press working after each.

## 10. Second audit and review (2026-12-29, after 0.3.1)

**Fixed**
- **The import warning missed commands** on a double tap, a toggle and in knob modes (0.3.0 and 0.3.1): such a
  profile was imported without a warning. The warning and page-link remapping now share one walk over every
  action, and a test fails if a new action field is left out of it.
- Page links in a double tap, a toggle or a knob mode pointed at the wrong page after a page was deleted.
- An edit, undo or restore that cannot be written no longer shows as done; a profile is deleted only after a
  verified backup. Turning pages keeps working when the disk refuses the save.
- The inspector reloads after undo, paste, an image drop, a swap and a page delete. It kept the old values and
  the next edit saved them back.

**Not covered:** the SwiftUI reload itself has no test, only the signal that triggers it.
