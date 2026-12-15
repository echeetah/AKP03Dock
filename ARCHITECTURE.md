# AKP03Dock — Architecture & Working Notes

Orientation document for anyone (human or agent) picking this codebase up. It covers how the
pieces fit together, the hardware facts that were expensive to establish, and the traps that
have already bitten this project once.

**Read this before changing rendering, threading, or the HID layer.** Several of the
"obvious" simplifications here are wrong for reasons that cost hours to discover.

---


**`DockController` is one class in five files.** The class (`DockController.swift`) holds its state,
components, start-up and error reporting. Extensions hold the behaviour:
- `+Input` — key and knob events, long press, the waking press;
- `+Rendering` — the deck, previews, the press animation, knob readouts, re-initialisation;
- `+Profiles` — auto-switching, pages, folders, edits, key moves, undo and versions;
- `+Lifecycle` — idle sleep, sleep/wake, brightness, boot logo.

Swift extensions cannot hold stored properties, so any new state goes in the class itself, in the
section marked for it.
## What this is

A lightweight native macOS replacement for AJAZZ's official 1.4 GB "Stream Dock" app, driving
an **AJAZZ AKP03E** stream-deck device. Menu-bar app (`MenuBarExtra`), no Dock icon, launches
at login, plus an optional configurator window.

## Targets (`Package.swift`)

| Target | Path | Depends on | Role |
|---|---|---|---|
| `HID` | `Sources/HID` | — | IOKit device I/O, wire protocol, image encoding. No app logic. |
| `Core` | `Sources/Core` | HID | Controller, profiles, actions, widgets, OBS, rendering. No SwiftUI. |
| `App` | `Sources/App` | HID, Core | SwiftUI menu bar + configurator. |
| `CLI` | `Sources/CLI` | HID, Core | `akp03-cli`, a bare driver harness + hardware diagnostics. |

`Core` must stay SwiftUI-free so it is testable and so the CLI can link it.

### CLI diagnostics

Both work without touching profiles, and `--render-sheet` needs no hardware at all:

```bash
swift run akp03-cli --watch-input          # raw action code + current interpretation, per event
swift run akp03-cli --render-sheet out.png # contact sheet of every widget
swift run akp03-cli --render-icon <bundle-id> out.png  # one app-icon key, badge and all
swift run akp03-cli --diagnose-size        # screen-size residual test
swift run akp03-cli --diagnose-align       # rotation/centring calibration target
```

`--render-sheet` is the fast way to check widget layout: text colliding with the gauge arc is
otherwise only visible by photographing a physical deck.

## Hardware facts (established, do not re-derive)

- **VID `0x0300`, PID `0x3002`** for the AKP03E. Confirmed via `ioreg` and a live connection.
  Scratch scripts floating around use `0x3563`; that is wrong.
- The matching HID interface is the one with **usage page `0xFFA0`, usage `1`**. The device
  exposes others; opening the wrong one does nothing useful.
- The device is opened with **`kIOHIDOptionsTypeSeizeDevice`**, so only one process can hold
  it. If images stop appearing, check for a stale `akp03-cli` or a second app instance:
  ```bash
  pkill -9 -f akp03-cli; pkill -9 -f AKP03DockApp
  ```
  (Note the two separate commands — `pkill -f "a\|b"` does *not* work in zsh; that mistake
  once left five processes holding the device and invalidated a whole diagnostic session.)
- **Key image size is 60x60.** Measured on hardware with `akp03-cli --diagnose-size`, which
  floods each key and overpaints it at candidate sizes. The independent Rust `ajazz-sdk` uses the
  same value. **The firmware clips anything
  larger**, which is why test patterns rendered at 68 and 72 produced pixel-identical
  leftovers. Do not inflate `ImageRenderer.defaultSize` to chase visual artifacts.
- **The panel is one continuous 320x240 screen**, software-divided into key cells. Only the
  boot logo can paint the whole panel, including the gaps between cells. This is why
  `DockController` calls `clearAllButtons()` on connect: without it, boot-logo remnants frame
  every icon for the entire session.
- The AKP03E's framebuffer is **portrait-native**, so button images need a **90° clockwise
  rotation** (`DeviceModel.requiresImageRotation`). `akp03`/`akp03r` are untested on real
  hardware and keep the prior assumption.
- Display button codes are `0x01`-`0x06`; the three side buttons are `0x25`, `0x30`, `0x31`.
  These have not been re-verified against hardware the way the encoders were, but the icons
  land in the expected cells and presses fire the expected actions, so the ordering is
  effectively confirmed in use.
- **The device reports a press and its release with the SAME action code, and byte 10 says
  which.** Byte 9 carries `0x01` both when display button 1 goes down and when it comes back
  up; byte 10 is `0x01` for down and `0x00` for up. The state byte was only noticed on
  2026-12-15, from raw reports logged in a hardware run. Until then `InputEventPairer` paired
  reports by alternation. That broke after idle sleep: **a sleeping deck drops the press and
  sends only the release**, so alternation read every later report of that key the wrong way
  round. The pairer now trusts byte 10 once it has seen a `0x01`, and falls back to alternation
  for firmware that never sends it.

  This was originally misread as "the device only reports presses". The cost was that **every
  button action executed twice** — a hotkey typed itself twice, and an OBS "toggle recording"
  button toggled twice and so appeared to do nothing. Measured on hardware while holding a key
  for three seconds:

  ```
  [170.498s] raw 0x01     <- pressed
  [173.198s] raw 0x01     <- released, 2.7s later
  ```

  The gap tracking the hold duration is what proves these are a pair, not a repeated report.
  **Rotation is not paired** — a detent has no release, and raw logs show odd detent counts,
  which would be impossible if rotations came in pairs.

  `AKP03Protocol.parseInputReport` is a stateless decode and returns `.buttonDown` for both
  halves; use the driver's paired events, not that function directly.

### Encoder mapping (measured, not guessed)

The action codes are **not** in index order, and encoders 0 and 1 were once transposed —
an action configured on the large knob fired when the small left knob was turned.

| Index | Physical knob | CW | CCW | Press |
|---|---|---|---|---|
| 0 | **Large** | `0x51` | `0x50` | `0x35` |
| 1 | Small, lower **left** | `0x91` | `0x90` | `0x33` |
| 2 | Small, lower **right** | `0x61` | `0x60` | `0x34` |

Indices follow the configurator's preview layout so "Knob 1" is the knob the user is pointing
at. `testEncoderMappingMatchesHardware` locks this in — do not reorder the constants to look
tidier. Re-measure at any time with:

```bash
pkill -9 -f AKP03DockApp          # the device is seized exclusively
swift run akp03-cli --watch-input # prints raw code + current interpretation per event
```

## Wire protocol (`AKP03Protocol`)

Every output report is **1025 bytes**: `[0x00 report ID]["CRT"][0x00 0x00][command][zero pad]`.

| Command | ASCII | Meaning |
|---|---|---|
| `DIS` | discover | initialize |
| `LIG` | light | brightness (0–100) |
| `BAT` | — | announce an incoming key image (length + 1-indexed key) |
| `LOG` | — | announce an incoming boot logo |
| `CLE` | clear | clear one key, or `0xFF` for all |
| `STP` | — | flush/commit pending image writes |
| `HAN` | — | sleep |
| `CONNECT` | — | keep-alive |

An image transfer is **not atomic at the report level**: a `BAT` announce is followed by N
1024-byte chunks the firmware reassembles *in arrival order*. See "Threading" below — this is
why the driver holds a lock across whole command sequences.

Input reports carry the action code at **byte 9**. Keys are 1-indexed on the wire, 0-indexed
everywhere in Swift; `AKP03HIDDriver.setButtonImage` does the `+1`.

## Data model (`Sources/Core/Models/Models.swift`)

```
Profile ── pages: [Page] ── buttons: [Int: ButtonConfig]   // 0-5 LCD, 6-8 side buttons
        │                └─ encoders: [Int: EncoderConfig] // 0-2
        └─ appBundleIdentifier   // drives auto-switching
```

Profiles are one JSON file each in `~/Library/Application Support/AKP03Dock/Profiles/`, named
by UUID, written atomically. `ProfileManager.loadProfiles()` decodes each file independently
and **skips** unreadable ones — a single corrupt file must never take down the whole set.

**Multi-page support is currently dead code**: the model and `switchPage` work, but the
configurator has no "add page" control, so every profile has exactly one page and
`Action.switchPage` is unreachable. Wiring up a page-add button is the cheapest way to unlock
it (see ROADMAP "Folders").

## Actions (`Sources/Core/ActionExecutor.swift`)

Ten action types: hotkey, **mouse**, launch app, open URL, media control, shell command,
OBS, widget, switch page, switch profile, multi-action.

Three of them post **synthetic input events** through `CGEventSource(.hidSystemState)` —
hotkey, mouse, and any multi-action containing one. These enter the system where hardware
events do, so applications cannot distinguish them, but macOS **silently discards them** if
the process is not Accessibility-trusted. `DockController.warnIfInputActionBlocked` recurses
into multi-actions and surfaces that as a real error rather than letting the button appear
inert. Any new action type that synthesizes input must be added to `postsSyntheticInput`.

Mouse specifics worth knowing before changing them:

- Scroll uses `.line` units (wheel notches), not pixels — one encoder detent should feel like
  one notch of a real wheel. CoreGraphics sign convention: **positive `wheel1` scrolls up,
  positive `wheel2` scrolls left.**
- Scroll directions are named for the *gesture*, not for what happens on screen. macOS applies
  the user's "Natural scrolling" preference downstream, exactly as it does for real hardware —
  do not try to compensate for it here, or the setting gets applied twice.
- Clicks fire at the pointer's **current** location; the dock never moves the cursor, since a
  deck press should not yank the pointer away from what the user is doing.
- A double-click is one click stream with an incrementing `.mouseEventClickState` field, not
  two separate clicks. Without that field apps see two singles and never trigger double-click
  behaviour.
- Middle click is `otherMouseDown/Up` + `CGMouseButton.center`.

The knob "Scroll Wheel" preset (rotation scrolls, press middle-clicks) lives in
`EncoderInspectorView.applyScrollPreset`.

`MouseActionFields` (in Core, deliberately SwiftUI-free) is the flat model <-> editor bridge,
so the three call sites that edit a mouse action — button inspector, encoder inspector,
multi-action step — share one editor and one round-trip that is unit-tested.

### Long press

A button's optional `longPressAction` changes *when* its primary action fires:

- **No long press bound** — the primary action runs on `buttonDown`, which feels immediate.
- **Long press bound** — the primary action is deferred to `buttonUp`, because a press cannot
  be known to be short until it ends. The long action fires on a timer the moment the 0.5s
  threshold passes, while the key is still held, so the user gets feedback rather than having
  to guess how long is long enough; a flag then stops the release from also firing the short
  action.

The threshold is one global constant, not a per-button setting — it is muscle memory and
should feel the same across the deck. `Action.isNone` exists so that a long press explicitly
set to "None" is treated as unbound, rather than silently deferring the primary action.

### Folders

A folder is just a page, plus a navigation stack in `DockController`. `Action.openFolder`
pushes the current page index and switches; `Action.folderBack` pops. Because it is a stack
rather than a fixed target, the same folder can be opened from several places and still return
to wherever you came from, and folders nest.

`Action.switchPage` deliberately does **not** touch the stack: it means "go here", not "go
inside", so a stray back button can't unwind a navigation the user never made. The stack is
cleared on profile switch and page deletion, where remembered indices would dangle.

`addFolderPage()` pre-fills key 0 with a Back button. It is an ordinary button the user can
move, restyle or delete — silently reserving a key that didn't appear in the configurator
would make the deck and the editor disagree about what is on the page.

### The configurator's hardware mockup

`DeckFaceLayout` (Core) holds the device's face geometry in **millimetres**, measured off a
straight-on product photograph and then corrected for parallax.

**The photograph lies about the knobs.** They are tall cylinders shot at an angle, so what you
measure is the top disc, displaced from where the knob actually meets the face — and displaced
*further* for the taller large knob than for the small ones. Measuring the discs put the large
knob 4.4mm right of where it belongs, and the same effect pushed the measured side buttons left
of the key columns they sit under.

So positions are **derived from a few anchors** rather than listed as measurements, which makes
the symmetries the hardware is designed around structural instead of coincidental:

- side buttons are centred under the key columns;
- the large knob is centred horizontally between the two small knobs;
- the large knob is centred vertically between the two key rows;
- the small knobs share their row with the side buttons.

The knob cluster's own position is derived too: it sits **equidistant from the key grid and
from the right edge of the face**, 9.8mm on each side. Placed by the photograph instead it had
3.5mm of clearance on the left against 16mm of empty body on the right, which read as the knobs
being lumped in with the key grid rather than forming their own group. Note that the small pair
is wider than the large knob (44.2mm against 34.3mm), so the small knobs define the cluster's
edges.

| Control | Size | Placement |
|---|---|---|
| Keys | 18mm square | columns 17.9 / 37.55 / 57.2, rows 16.8 / 38.0 |
| Side buttons | ⌀13mm | centred under the key columns, on the bottom row |
| Large knob | ⌀34.3mm | cluster centre, centred between the key rows |
| Small knobs | ⌀18mm | ±13.1mm around the large knob, on the bottom row |

The bottom row's centreline is derived too: it sits so the row's **lowest point clears the
bottom edge by the same margin the key grid has at the top** (7.8mm), which balances the face
vertically. That lowest point is a small knob rather than a side button — the knobs are the
larger of the two, so measuring from the buttons would leave the knobs hanging closer to the
edge than intended. Placed lower, the row read as crowding the bottom edge even while the raw
clearance looked adequate; the knobs carry more visual weight than their numbers suggest.

Millimetres keep the numbers checkable against the real object and leave one scale factor as
the view's only decision. `DeckFaceView` places everything absolutely — the controls do not
line up on any grid a stack could express, since the small knobs share a baseline with the side
buttons while the large knob sits alone above them.

The proportion that matters most: **the large knob is nearly twice a key's width.** The
previous hand-drawn mockup made it *smaller* than a key, and nothing else about that drawing
read as this device. `testFaceLayoutIsPhysicallyCoherent` guards the geometry — everything on
the face, nothing overlapping, even pitches — since hand-entered measurements are exactly the
kind of data one stray digit ruins silently.

### Live key previews

The mockup's six keys show **the real device image**, produced by
`DockController.previewImage(forButton:pixelSize:)` — the same `ImageRenderer` call that feeds
the hardware, with the same status-indicator logic. The mockup used to draw its own
approximation of each key (a SwiftUI symbol here, the word "GIF" there), which showed the
user's intent rather than the result.

Three deliberate differences from the device render:

- **Not rotated** — the 90° turn is a quirk of the portrait framebuffer and would show every
  icon on its side.
- **Rendered at twice the on-screen point size**, which is safe because every dimension in the
  renderer is a fraction of `size`: a bigger render is the identical layout at higher
  resolution, nothing reflows.
- **No centering nudge.** That offset exists so content *appears* centred inside the physical
  button window, whose cell sits off-centre. The mockup draws a plain square with nothing to
  compensate for, so applying it there double-counts and shows everything shifted up and right
  of where it actually looks on the deck. `testCenteringNudgeShiftsUpAndRightByTheRightAmount`
  measures the offset as a centroid rather than by eye — it is a few pixels, and "looks about
  right" is precisely how it slipped into the preview unnoticed.

Refresh is driven by one 8 Hz ticker owned by `DeckFaceView`, so it stops when the configurator
window closes. Static sources render once and only on config change; only live widgets and GIFs
follow the tick. GIF previews advance one frame per tick, which is an approximation of the
file's authored rate — matching it exactly would mean a second animation clock beside
`GIFAnimator`'s, to preview a thumbnail.

`previewRevision` on the controller covers changes that leave every button's configuration
untouched but still alter the rendering: a new deck theme, an OBS state change, a page switch.
`renderCurrentPage()` bumps it, which is by definition the "keys should look different now"
event.

Check the mockup without launching the app or opening a window:

```bash
swift run AKP03DockApp --render-mockup /tmp/mockup.png
```

It renders the real `DeckFaceView` through `SwiftUI.ImageRenderer`, not a copy, so it cannot
drift from what the app shows.

### Automatic profile switching

A profile with an `appBundleIdentifier` is activated when that app comes to the front — and,
just as importantly, **left when it stops being frontmost**. Only the first half existed
originally, which mattered because the deck's keys send keystrokes to whatever application is
frontmost: a DaVinci Resolve page left up after switching to Finder sends `⌘B` to Finder on the
next press.

The rule lives in `DockController.profileSwitchTarget`, which is pure and static so it can be
tested without a device, a profile store or a running app. It returns to the last profile the
user chose *deliberately* — automatic switches don't update that — and falls back to the first
profile with no app association, since one that has an association would only be switched away
from again on the next app change.

`StatusMonitor.onRunningAppsChanged` covers apps launching and quitting, which activation
notifications don't reliably report: quitting an app used to leave its key showing a status dot
for a process that no longer existed until something else was clicked.

## Threading model — the part that breaks if you guess

Five independent execution contexts touch the device:

1. **Main thread** — all `@Published` state, all SwiftUI, all `DockController` public methods.
2. **`DockController.renderQueue`** — full-page and single-button renders.
3. **`WidgetEngine`'s queue** — a 1 Hz timer repainting live widgets.
4. **`GIFAnimator`'s queue** — a 20 Hz master tick repainting animation frames.
5. **The HID callback thread** — device connect/disconnect and input reports.

Rules that are load-bearing:

- **`AKP03HIDDriver` serializes command *sequences* with `ioLock` (recursive).** Contexts 2–4
  all push images concurrently; without the lock two transfers interleave their chunks and the
  device reassembles a corrupt JPEG. The lock is recursive because `clearAllButtons` calls
  `flush`.
- **Background closures must never read `@Published` properties.** `DockController` snapshots
  `brightness` / `activePage` / `rotate` on the main thread *before* hopping to `renderQueue`,
  and keeps a lock-protected mirror (`safeIsConnected` / `safeIsSleeping`) for the widget and
  GIF callbacks, which run on their own queues.
- **`WidgetEngine.updateWidget(forButton:)` must be called on any single-button edit.** A
  single-button render that doesn't update the engine's per-button map gets silently
  overwritten by the next 1 Hz tick, which still repaints the *old* widget type. This was a
  real user-visible bug ("new icon appears for a second, then the old one comes back").
- **`ImageRenderer.render` draws into a private `CGBitmapContext`**, pushed onto
  `NSGraphicsContext.current` (which is per-thread) so the existing AppKit drawing code works
  unchanged while each caller gets an isolated destination. It must never go back to
  `NSImage.lockFocus()`: that draws through shared window-server state and is main-thread
  only, while this function is called from three background queues.
- `SystemMetricsProvider` keeps mutable `static` sampling state (previous CPU ticks, previous
  network counters). It is effectively single-writer today (the widget queue), but it is not
  synchronized — don't start calling it from a second queue without adding a lock.

## Startup sequence — and the class of bug it has produced twice

The app is headless at login: **no window opens.** Anything initialized from a view's
`.onAppear` therefore never runs on a normal boot.

- `AppDelegate.applicationDidFinishLaunching` → `DockController.shared.start()`. This used to
  live in the configurator window's `onAppear`, so the deck stayed blank after every reboot
  until the user manually opened the configurator.
- `start()` is idempotent (`hasStarted`); a second call would re-register every device
  callback and re-subscribe to OBS.
- `start()` also calls `obsClient.connectIfConfigured()` — same bug, same shape: OBS only ever
  connected when the user opened the config sheet and pressed Connect, so OBS buttons and
  status dots were dead after a login-launch. It is gated on `SettingsStore.obsConfigured` so
  users who never use OBS don't get a perpetual background reconnect loop.

**If you add any new subsystem, initialize it in `DockController.start()`, never in a view.**

### Colour spaces and byte order in the renderer

Two mistakes here have already shipped, both silent:

- The render bitmap is **`premultipliedFirst` with no byte-order flag**, so the bytes are laid
  out **A, R, G, B** — not the B, G, R, A of `byteOrder32Little`. Reading it as the latter
  samples the alpha byte as blue, which tinted every pressed cell bright blue.
- Build sampled colours in **DeviceRGB**, matching the context. `CGColor(red:green:blue:alpha:)`
  produces an *sRGB* colour, and filling a DeviceRGB context with it silently converts between
  spaces and shifts the result a few points off.

`testPressedVariantKeepsBackgroundColour` guards both.

### Widget layout

All widgets share two bands, defined in `ImageRenderer.WidgetLayout`: a small secondary line in
the **header band** at the top, and the value in the **reading band** below it. Keeping to them
is what makes six different widgets read as one family on the deck.

Two rules that are easy to get wrong:

- **A two-line reading sits higher than a gauge's single value** (`twoLineCenterY` vs
  `gaugeCenterY`). A gauge's value is visually anchored by the arc drawn around it, so it can
  sit low and still look held in place; a bare pair of lines has nothing around it, and
  centring it on the same line drags the widget's weight below every gauge beside it.
- **Never use an absolute offset.** The clock's time was positioned at a literal `4` points,
  which meant its layout differed between the 60px device render and the larger preview render.
  Everything is a fraction of `size`.

The clock puts the date *above* the time for the same family reason — slightly against
convention for a clock face, but glanceability across six keys beats that convention.

`testWidgetsAreVerticallyBalanced` measures each widget's ink centroid and asserts they cluster.
This is not something the eye judges reliably across small cells: the clock used to sit at 0.54
of its cell against the gauges' 0.41-0.44, and it did not look obviously wrong on its own.

## Press animation

A genuine press/release animation, now that releases are recognised: `buttonDown` pushes a
frame with the content shrunk toward the centre (`ImageRenderer.render(pressScale:)`), and
`buttonUp` restores the normal frame. A generous 10-second force-restore guards against a
dropped release report leaving a key shrunk forever — deliberately long, since a key can be
held legitimately and guessing a release would break long-press bindings.

`pressScale` keeps the background filling the cell and only shrinks the content. The
background colour is **sampled from the finished image's corner pixel** rather than re-derived
from the `ImageSource` — one trick that covers every icon style (flat colour, the dark backdrop
behind symbols and app icons, widget backdrops) without duplicating `render`'s background logic.

Known limitation: on a button showing an animated GIF the 20 Hz animator tick overwrites the
pressed frame almost immediately, so the effect is barely visible there. Live widgets tick at
1 Hz and are fine.

**The restore captures the config as it was at the moment of the press**, so anything that
changes what a key should show before the 0.2s is up must cancel it —
`cancelPendingPressRestores()` runs at the top of every full-page render and for the affected
key on every single-button render. Without that, pressing a key bound to "open folder"
switched the page and then had the *previous* page's icon painted back over the new one; if
the new key wasn't a live widget nothing ever repainted it, so the wrong icon simply stayed.
`renderQueue` being serial is what guarantees the cancel beats the scheduled work item.

The pressed frame is rendered from the `ImageSource`, so it must scale the image the same way
the normal frame does — see the scaling-policy note under "Rendering pipeline".

## Notification badges

`DockBadgeReader` walks the Dock's accessibility tree and reads each tile's `AXStatusLabel`.
**There is no public API for reading another app's badge**; that attribute is verified to exist
but is not contractual and can vanish in any macOS release.

It was built despite being the same class of fragility as the declined temperature widget
because it fails differently: when the attribute goes away it returns nil and no badge draws.
A silently-absent badge is acceptable; a silently-wrong temperature was not. Apply that test to
any future unofficial-API feature.

Tiles are matched to apps by `AXURL` resolved to a bundle identifier, not by title — titles are
localised display names that can collide. Only apps in the Dock, that badge themselves, can be
read at all.

**Reacting to new ones.** `DockController` polls the badge counts of the app icons on the
current page every 3 seconds, and a count going *up* bounces that key — two scale dips over
half a second, the way the Dock bounces an icon. Motion rather than a colour flash, because
motion is what peripheral vision catches and it needs no colour that works against every theme
and every app icon.

Two things that are easy to break here:

- **`refreshNotificationWatch()` must stay idempotent.** It is called from
  `renderCurrentPage()`, which fires on every OBS state change; if it reset the baseline each
  time, no notification would ever be seen as new and the bounce would never play. It compares
  the watched set and no-ops when unchanged.
- **The first poll only establishes a baseline.** Five unread messages already sitting there are
  not five messages arriving.

**Every device-bound render goes through `DockController.KeyRenderPlan`.** The status
indicator's colour is computed *outside* `ImageRenderer` and passed in as a parameter, so any
render path that assembled its own `ImageRenderer.render(...)` call silently dropped it — four
of six call sites did, which is why pressing a key restored it without its status dot and the
dot stayed gone until the next full-page render. The plan also forces the main-thread reads
(`obsClient`, `activeProfile`, `NSWorkspace`, `detectedModel`) to happen on the main thread,
where they belong; the full-page render had been computing status colours on the render queue.

The one sanctioned exception is `previewImage`, which deliberately renders differently anyway:
no rotation and no centering nudge.

### Reacting to notifications that carry no badge — investigated and abandoned

An app that posts a notification without badging its icon (Telegram with its badge counter off)
is invisible to `DockBadgeReader`. Two routes were tried on macOS 26 and **both are dead**;
recording that here so nobody spends the time again.

**macOS's notification database** (`~/Library/Group Containers/group.com.apple.usernoted/db2/db`)
reads fine with Full Disk Access, but is no longer the live store. On this machine its newest
`record` row was two days old while notifications were arriving continuously, Telegram had no
row in `delivered` at all, and only the write-ahead log was being touched. Whatever macOS 26
does with delivered notifications, it is not putting them here in a form this schema exposes.

**The Notification Center UI over the Accessibility API** — `com.apple.notificationcenterui` is
accessible and answers attribute queries, but reports **zero windows** even immediately after a
banner is posted. Banners are not exposed as accessible windows.

The implementation of the first route is in git history if a future macOS makes it viable
again. It was removed rather than left switched off: it required Full Disk Access, a far
broader permission than anything else this app asks for, in exchange for doing nothing.

**Corner decorations.****Corner decorations.** The badge owns the **top-right** by iOS and Dock convention — that is
where a user looks for a count. The dynamic status indicator therefore sits **bottom-left**:
both were drawn top-right originally, and the first key that had a live badge rendered with the
status dot sitting squarely on the number. Both are inset by at least
`ImageRenderer.centeringNudge`, since the whole context is translated by that much and anything
flush against an edge gets pushed off it — which clipped that same first badge on two sides.

Bounce frames and the press animation's restore share `pendingKeyRestores`, so pressing a key
mid-bounce cancels the rest of it rather than the two fighting over the same key.

## Theming

There is one look: the industrial panel (design probe 03, `docs/design/`). `DeckTheme` (Core)
still exists so the renderer's colours live in one place, but `DeckTheme.all` holds only
`industrialBraun`; any older saved id (Midnight, Nord, …) falls back to it.

**When adding a widget or icon style, take colours from the theme rather than writing
literals.** The one deliberate exception is the low-battery warning colour: a warning must not
be toned down.

- **Widgets** use the panel layout in `ImageRenderer.drawPanelWidget`: label left, real-data
  tag right, dot-matrix reading (Doto, registered by the app at launch; monospaced fallback in
  tests), segmented level bar or footer.
- **Icons** (SF Symbols, app icons, images, GIF frames) pass through the dither chosen in Setup (`DitherStyle`, default Bayer 8×8 + accent; probe: `docs/design/dither-probe-01.png`) via
  `ImageRenderer.ditherContext`: an ordered Bayer dither, `ditherGrid` (60) dots per side; saturated source colours become accent dots,
  with contrast stretched over the icon so a light shape on a coloured app tile survives.
  Widgets and colour cells are not dithered.
- The configurator is always dark and draws key screens at 85% of the keycap
  (`ButtonPreviewCell.screenScale`) to match the lit area on the hardware. Device output is unscaled.

Check the configurator without opening it:

```bash
.build/debug/AKP03DockApp --render-window /tmp/win.png [--sheet obs|symbols|setup]
.build/debug/AKP03DockApp --render-mockup /tmp/mockup.png
```

## Rendering pipeline

```
ButtonConfig.imageSource
   → ImageRenderer.render(source:title:size:statusColor:rotate:)   // 60x60 NSImage
   → ImageEncoder.rotateImage90DegreesClockwise                    // if model requires
   → ImageEncoder.encodeToJPEG(quality: 0.9)
   → AKP03HIDDriver.setButtonImage(index, jpegData)                // BAT + chunks
   → AKP03HIDDriver.flush()                                        // STP
```

**One scaling policy, everywhere: aspect fill.** Every path that puts a picture into a key
cell — still images, app icons, and GIF frames — scales to cover and crops the overflow.
`ImageEncoder.resizeImage` *stretches* and must not be used for key images; use
`resizeImageAspectFill`. GIF frames used the stretching one while the press animation rendered
the same file through the aspect-filling still-image path, so pressing a GIF button snapped
the picture to a different geometry and back. The boot logo is the one legitimate caller of
the stretching resize, since it is authored at the panel's own 240x320 aspect.

Rotation is applied **inside** `ImageRenderer.render`, so callers pass `rotate:` and get
device-ready bytes. Diagnostics in `Sources/CLI/main.swift` bypass the renderer and must apply
rotation themselves — forgetting to do so once produced a diagnostic where "everything was in
the wrong place", which nearly sent the size investigation down another wrong path.

Six icon styles: SF Symbol, live widget, animated GIF, colour+text, custom image file, and
live app icon (resolved through `NSWorkspace` at render time, so it tracks app updates).

## Known cosmetic issue

The 60x60 cell sits off-centre inside the ~66px physical button window: ~1px margin on the
left/bottom versus ~5px on the top/right, measured on hardware. Possible fix is nudging
rendered content ~2px toward the top-right inside the canvas. Not done — see ROADMAP.md.

## Code signing & TCC — read this before debugging "permission granted but nothing happens"

Accessibility (and Input Monitoring, and friends) are **not** granted to a bundle identifier.
TCC stores a *code signing requirement* next to each grant, and checks the running binary
against it.

For an **ad-hoc** signature that requirement pins the binary's **cdhash** — which changes on
every rebuild. So after any rebuild:

- System Settings still lists the app, still ticked, looking perfectly fine.
- `AXIsProcessTrusted()` returns **false**.
- Every hotkey and mouse action is silently dropped, with no error anywhere.

This exact failure cost a debugging session: mouse scroll appeared broken immediately after
being implemented, and the code was fine — the grant had been invalidated by two rebuilds.

To diagnose it, compare the stored requirement against the current binary:

```bash
sqlite3 /Library/Application\ Support/com.apple.TCC/TCC.db \
  "select writefile('/tmp/req.csreq', csreq) from access \
   where service='kTCCServiceAccessibility' and client='com.akp03dock.app';"
csreq -r- -t < /tmp/req.csreq          # prints: cdhash H"..."
codesign -dv --verbose=4 "dist/AKP03 Dock.app" 2>&1 | grep CDHash
```

Different hashes = stale grant. Fix with `tccutil reset Accessibility com.akp03dock.app`,
then re-approve.

`scripts/build_app_bundle.sh` now signs with an **Apple Development certificate** when one is
in the keychain, so the requirement keys off the certificate + bundle ID and survives
rebuilds. It falls back to ad-hoc with a warning if no certificate is available. Override with
`SIGN_IDENTITY=...`.

Two more traps in the same area:

- **Running the binary from a terminal is not a valid test of permissions.** TCC attributes
  the grant to the responsible parent process, so `./AKP03 Dock.app/Contents/MacOS/AKP03DockApp`
  inherits the terminal's Accessibility grant and reports `trusted: true` even when the
  double-clicked app would not. Test with `open` and read the banner in the configurator.
- `DockController.start()` logs `Accessibility trusted: <bool>` and requests permission at
  launch if missing — the app is headless, so a permission only requested from a window may
  never be requested at all.

## Testing

`swift test` (9 tests). Requires a full Xcode toolchain for XCTest:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

Tests cover protocol packet shapes, profile JSON round-tripping, corrupt-profile resilience,
renderer smoke tests, OBS auth hashing, system metrics bounds, settings persistence, and the
POSIX-path-to-file-URL invariant. There is **no hardware in the loop** — anything about actual
on-device appearance has to be verified with the physical unit and a photo.

To build and install the real app bundle:

```bash
./scripts/build_app_bundle.sh          # builds, signs, installs to /Applications
NO_INSTALL=1 ./scripts/build_app_bundle.sh   # stage in dist/ only
INSTALL_DIR=~/Applications ./scripts/build_app_bundle.sh
```

**The app installs to `/Applications`, and the staged copy in `dist/` is deleted afterwards.**
Both details matter:

- TCC permissions (Accessibility, and Full Disk Access if badge-less notifications are used)
  are granted to a specific app. Pointing them at a bundle inside a build directory that is
  wiped on every rebuild is asking for trouble, and launch-at-login records a path too.
- Two bundles sharing an identifier confuse Launch Services: with a copy left in `dist/`,
  macOS resolved `com.akp03dock.app` to *that* one first, so `open -b` and launch-at-login
  could latch onto a bundle the next build deletes.

Grants survive rebuilds because the app is signed with a certificate rather than ad-hoc — see
the code-signing section. They survive the move to `/Applications` for the same reason: the
requirement is keyed to the identifier and certificate, not a path.

## Traps, in one list

1. `URL(string:)` on a bare POSIX path returns a scheme-less non-file URL that ImageIO refuses.
   Always `URL(fileURLWithPath:)`. This silently broke GIF playback for every path.
2. `UInt8(someDouble)` **traps** on out-of-range or NaN. Clamp anything user-supplied first.
3. `NSColor.redComponent` raises an uncatchable ObjC exception for non-RGB colour spaces.
   Always `usingColorSpace(.sRGB)` first — SwiftUI's ColorPicker can hand back catalog colours.
4. Escaping closures that capture `self` from inside `deinit` resurrect a dying object.
   `OBSClient.deinit` must not call anything that hops to the main queue.
5. SwiftUI reuses inspector views in place, so `.onChange` closures capture a **stale** index
   and write edits to the wrong button. The `.id(index)` in `SettingsView` forces a fresh view
   per selection; removing it reintroduces silent data corruption.
6. `ProfileManager.saveProfile` must keep its in-memory array in sync with disk, or any later
   re-derivation reverts every edit made since launch.
7. Anything gated on a window appearing does not run at login. See "Startup sequence".
