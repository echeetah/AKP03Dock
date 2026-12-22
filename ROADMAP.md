# Roadmap

Feature backlog compiled from the official Ajazz Stream Dock app, Elgato Stream Deck, and the
open-source Bitfocus Companion project, plus technical debt surfaced by the code audit.

Sources:
- Ajazz AKP03 official manual (plugin store, icon packs, audio control, profile sharing)
- Elgato Stream Deck (folders, multi-actions, plugin marketplace, smart profiles)
- Bitfocus Companion (open source; feedback, stacked actions, button designer)

## Recently finished

The hardware mockup in the configurator, rebuilt from measured millimetre dimensions with live
per-key previews rendered by the same code that feeds the device; widget vertical balance;

Deck themes (Midnight, Nord, Sunset, Mono, Paper) with a live swatch picker; long-press
actions; folders; profile import/export and automatic backups; Now Playing widget; Run
Shortcut action; copy/paste of button configs; idle auto-sleep; SF Symbol browser; dynamic
status indicators; notification badges; the icon-centering correction; and GIF frames paced by deadline instead of
a polling tick.

Press animation (0.2s shrink on press, one policy for scaling every key image); page add and
delete, which made multi-page support and the `switchPage` action reachable at all; mouse
scroll and click actions; live app icons; correct encoder mapping; press/release pairing,
which had been making every button action run twice; certificate signing so Accessibility
grants survive rebuilds; and the whole technical-debt list from the audit.

## What we already have

Profiles with auto-switch by app bundle ID; **10 action types** (hotkey, mouse, launch app,
open URL, media control, shell command, OBS, switch page, switch profile, multi-action);
**6 icon styles** (SF Symbol, live widget, animated GIF, colour+text, custom image, live app
icon); **6 live widgets** (CPU, RAM, clock, network, disk, battery); OBS WebSocket integration
with live state indicators; boot logo upload; brightness; sleep/wake; launch at login;
3 encoders with rotate + press actions; mouse scroll/click bindable to any control.

---

## Blocked — cannot be built as specified

*(Long-press actions and mouse click-and-drag used to head this section. They turned out not
to be blocked at all — the premise was wrong: the device does report releases, it just encodes
them with the same action code as the press. Both are now Tier 1 items below.)*

- **CPU/GPU temperature widget.** Researched and declined (2026-08-16). Apple Silicon exposes
  no public temperature API — only qualitative thermal-pressure buckets. Real numbers need the
  private `IOHIDEventSystemClient` trick that iStat Menus and `Stats` use, which can break on
  any macOS update and needs a per-chip sensor-name table for accuracy.
- **Per-app audio mixing.** No public macOS API outside accessibility hacks.

---

## Tier 1 — small, high value

*(Import/export, automatic backups, the Now Playing widget, long-press actions and folders are
all done — see Recently finished.)*

- ~~Long-press actions~~ — **done**. Every key can carry a second action on a 0.5s hold.

- ~~Folders~~ — **done**. `openFolder`/`folderBack` with a navigation stack, a breadcrumb in
  the configurator, and new folder pages pre-filled with a Back button.

### Declined — depend on an external service

- **Weather widget** and the **Claude usage-limit widget**. Both need a network API and a
  credential; out of scope for a personal offline tool.

## Tier 2 — meaningful features, more effort

- ~~Shortcuts.app integration~~ — **done**. `Run Shortcut` uses the `shortcuts` CLI, so
  Shortcuts.app is never brought to the front.
- ~~Dynamic button feedback~~ — **done** for anything checkable without blocking the render
  loop: app frontmost/running, active profile, current page/folder, playback state.
- ~~Copy/paste button config~~ — **done**, from the preview's context menu.
- ~~Idle auto-sleep~~ — **done**, off by default; the waking press doesn't fire its action.
- ~~Icon browser~~ — **done**, a curated searchable grid (SF Symbols cannot be enumerated
  through any public API, so an exhaustive list isn't possible).
- ~~Notification badges, and a bounce when one arrives~~ — **done**, with a caveat kept in the
  code: there is
  no public API, so it reads each Dock tile's `AXStatusLabel` through the Accessibility API.
  Verified to exist, but not contractual — Apple can remove it without warning. Built anyway
  because it degrades to *no badge* rather than to a wrong one, which is what separated it from
  the declined temperature widget. Only covers apps that are in the Dock and that badge
  themselves. A badge count going *up* also bounces the key, the way the Dock bounces an icon.
  Apps that post notifications *without* badging cannot be covered: both routes tried on
  macOS 26 are dead ends (the notification database is no longer the live store; banners are not
  exposed to the Accessibility API). See ARCHITECTURE.md.

## Declined for this project

Scoped out deliberately — this is a single-user, offline, personal tool:

- **Plugin architecture, Companion-style remote control, icon packs / profile sharing.** All
  only pay off with a user base this project doesn't have.
- **System audio control.** Not wanted.
- **Drag-and-drop reordering** in the configurator. Not wanted.
- **Weather and Claude usage widgets.** Need an external API and a credential.
- **CPU/GPU temperature widget, per-app audio mixing.** No public macOS API — see Blocked.

---

## Technical debt

All items from the audit are closed. Kept here as a record of what was done and why:

- ~~`ImageRenderer` drew with AppKit off the main thread~~ — now renders into a private
  `CGBitmapContext` pushed onto the per-thread `NSGraphicsContext`, so the AppKit drawing code
  is unchanged but each background queue gets an isolated destination.
- ~~No keep-alive heartbeat~~ — a 20-second timer runs while a device is connected.
- ~~Per-model image size not wired up~~ — the render path now uses
  `DeviceModel.buttonImageResolution`, snapshotted on the main thread alongside `rotate`.
- ~~Boot logo upload never verified the ACK~~ — `setBootLogo` now waits for `ACK OK` and
  throws `HIDError.timeout` after 5 seconds.
- ~~Firmware version never surfaced~~ — read on connect and shown in the configurator's
  status pill.
- ~~Auto-Switch field re-rendered the deck per keystroke~~ — now committed on Enter or focus
  loss.
- ~~Dead API~~ — `clearButton` is used by "Clear Button", `shutdown()` runs on app quit,
  `firmwareQueryReport` was deleted. `setMode` stays, unused, in case an untested model needs it before
  initialization.

Still open, and genuinely low priority:

- **Display and side button codes are not hardware-verified** the way the encoders now are
  (`0x01`-`0x06`, and `0x25`/`0x30`/`0x31`). They behave correctly in use.
  Setup → Copy Diagnostics lists the raw codes and would settle it in a minute.

## Resolved — icon off-centre in the button window

The firmware addresses a **60x60** cell per key (measured on hardware with
the former `akp03-cli --diagnose-size`; the independent Rust `ajazz-sdk` agrees), while the opening in the
button cap is slightly larger (~66px) and the cell sits off-centre inside it: measured on
hardware, ~1px of margin on the left/bottom against ~5px on the top/right.

Fixed by translating the whole drawing context up and to the right by half that difference
(`ImageRenderer.centeringNudgeFraction`). Background fills over-fill to compensate, since
translating the context would otherwise expose a bare strip on two edges. The nudge is
deliberately **not** applied to the configurator's on-screen previews, which draw a plain square
with nothing to compensate for.

Worth keeping in mind for anything that touches rendering:
- Images larger than 60px don't help — the firmware clips them back to the cell, which is why
  test patterns at 68 and 72 produced *identical* leftovers.
- Only the boot logo can paint the full 320x240 panel, including the ring outside each cell.

## Explicitly not planned

- Windows/Linux support — the entire point of this app is being a lightweight, native,
  macOS-only replacement for the 1.4 GB official one.
- Per-app audio mixing, and the temperature widget — see Blocked.
