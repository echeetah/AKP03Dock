# AKP03 Dock

A native macOS app for the **AJAZZ AKP03** family of stream decks: six 60×60 LCD keys, three round buttons
and three knobs. It replaces the vendor's Electron app with a small Swift menu bar app (4.5 MB, about 1 % CPU
at idle).

![The configurator](docs/screenshots/configurator.png)

<p>
  <img src="docs/screenshots/menubar.png" width="320" alt="Menu bar panel">
  <img src="docs/screenshots/deck-davinci-color.png" width="460" alt="DaVinci Resolve preset, colour screen">
</p>

> Not affiliated with AJAZZ or Mirabox. The protocol was worked out by watching the device on the USB bus,
> for interoperability; no vendor code or assets are included.

## Features

**Keys and knobs**
- Hotkeys, mouse clicks and scrolling, apps, URLs, media keys, **typed text**, shell commands, Shortcuts,
  OBS, and multi-actions.
- **Tap, double tap and long press**: up to three actions on one key.
- **Toggle keys**: presses alternate two actions, and the key shows a second icon while it is on.
- Knobs: separate actions for left, right and press, or **modes** — the press steps through volume, scroll,
  zoom, track and brightness, and the key above shows which mode is on.
- **Scriptable**: `akp03-cli press 4`, `set-text 2 "BUILD OK"`, `page 2` drive the running app.

**What the keys show**
- **Live widgets** in a dot-matrix panel style: CPU, RAM, disk, network, battery, clock, now playing,
  microphone and camera.
- **Knobs show their level.** Turning a volume knob shows the volume on the nearest key.
- **App icons with their notification badge**, plus a dot when the app is running or frontmost.
- SF Symbols, your own images and **animated GIFs**; drop an image file from Finder onto a key.
- All icons go through an **ordered dither** so they match the panel. Choose Bayer 8 + accent, Bayer 8 mono,
  Bayer 4 + accent, or the original colours.

**Profiles**
- **Profiles that follow the frontmost app.** The DaVinci profile appears when Resolve comes forward and goes
  away when it leaves.
- **Pages**, switched with the round buttons or with any key, and folders.

**Deck and app**
- Brightness, sleep when the deck is idle, sleep with the Mac, a custom boot logo.
- A dark or light configurator (Setup → Appearance), or one that follows macOS.
- Profiles are saved with automatic backups, before every overwrite or delete.
- Import asks first when a profile would run shell commands or Shortcuts.
- Setup → Copy Diagnostics puts versions, the deck and the recent log on the clipboard for a bug report.
- An optional daily update check (Setup → Check for Updates Daily, off by default): one anonymous request to
  the GitHub releases API, and a notice in the menu bar popover when a newer version is out.
- Import and export of profiles, with ready-made [presets](presets/README.md) for DaVinci Resolve (edit, tools
  and colour screens), Premiere Pro, OBS Studio, Figma, Ableton Live and Zoom.

## Supported devices

| Model | USB id | Status |
|---|---|---|
| AJAZZ AKP03E | `0300:3002` | Tested on hardware |
| AJAZZ AKP03, AKP03R, AKP03R rev. 2 | `0300:1001` / `1003` / `3003` | Recognised, untested |
| AJAZZ AKP03E `1002`, Mirabox N3, Soomfon Stream Controller SE, Mars Gaming MSD-TWO, TreasLin N3, Redragon Skyrider SS-551 | `0300:1002`, `6602:1000` / `1002`, `6603:1002` / `1003`, `1500:3001`, `0B00:1001`, `5548:1001`, `0200:2000` | Off by default: Setup → Devices → Allow Untested Models |

The second group shares the AKP03's input codes; key size and rotation come from the
[opendeck-akp03](https://github.com/4ndv/opendeck-akp03) device table and have not been checked here.
If you have one of the untested models, an issue with Setup → Copy Diagnostics and the result of
`akp03-cli --watch-input` helps a lot.

## Requirements

- macOS 13 Ventura or later
- Apple Silicon. The release build is `arm64`; Intel Macs can build from source.

## Install

1. Download `AKP03 Dock.zip` from [Releases](../../releases), unzip it, and move `AKP03 Dock.app` to
   `/Applications`.
2. **First launch.** The app is not notarized by Apple, so macOS will say it cannot check it for malicious
   software. Do one of the following, once:
   - Right-click the app → **Open** → **Open**.
   - **System Settings → Privacy & Security** → **Open Anyway**.
   - Run `xattr -dr com.apple.quarantine "/Applications/AKP03 Dock.app"`.
3. **Permissions.** macOS asks for these when a feature needs them:
   - **Accessibility** — sending keyboard shortcuts and reading Dock badges. Without it, hotkeys do nothing,
     and the window says so.
   - **Automation** for Music or Spotify — the now playing widget.

   With an unsigned build, macOS ties the Accessibility permission to that exact build. After updating, turn it
   off and on again in System Settings.
4. The app lives in the **menu bar**. Its panel switches profiles and pages and sets brightness. **Open
   Configurator** (⌘,) edits keys.

Close the vendor's Stream Dock app first: only one app can hold the device.

## Build from source

```bash
git clone https://github.com/echeetah/AKP03Dock.git
cd AKP03Dock
swift build                       # debug build
swift test                        # 46 tests, no hardware needed
./scripts/build_app_bundle.sh     # release .app, signed, installed to /Applications
NO_INSTALL=1 ./scripts/build_app_bundle.sh   # only stage it in dist/
```

The bundle script signs with the first code-signing identity it finds, or ad-hoc if there is none. A stable
certificate keeps the Accessibility permission across rebuilds; the script explains why.

The script builds for the Mac it runs on. A universal (Intel + Apple Silicon) bundle is not wired up yet;
`swift build -c release --arch arm64 --arch x86_64` builds the binary, but the script does not package it.

### Scripting the running app

While the app runs, `akp03-cli` drives it over a local socket that only your user can open
(`~/Library/Application Support/AKP03Dock/control.sock`). Keys are numbered as on the deck: 1–6 the
screen keys, 7–9 the buttons below. Text and images set this way are temporary: they cover the key
until `clear` or until the app quits, and are never saved into the profile.

```bash
akp03-cli status                      # ok connected=true ... page=1/3 overrides=
akp03-cli press 4                     # run key 4's action
akp03-cli set-text 2 "BUILD OK"       # show text on key 2
akp03-cli set-image 3 ~/Pictures/ci-red.png
akp03-cli clear all
akp03-cli page 2
```

Replies start with `ok` or `error`; the exit code is 0, 1 (error) or 2 (app not running), so a
script can turn a key into a build light, a timer or a status display.

### Command line

With the app quit, `akp03-cli` also talks to the deck directly:

```bash
swift run akp03-cli --watch-input      # print raw input codes: which key or knob sent what
swift run akp03-cli --diagnose-size    # find the real key image size on an unknown model
swift run akp03-cli --diagnose-align   # check image rotation and centring
```

The app binary also renders itself for screenshots and checks without a device:

```bash
.build/debug/AKP03DockApp --render-window shot.png [--sheet menubar|setup|obs|symbols]
.build/debug/AKP03DockApp --render-mockup deck.png [--profile Default] [--page 2]
```

## How it is built

```
Sources/HID    USB HID transport, protocol, input pairing, image encoding   (no AppKit UI)
Sources/Core   controller, profiles, actions, rendering, widgets, OBS
Sources/App    SwiftUI menu bar app and configurator
Sources/CLI    akp03-cli
```

- **[ARCHITECTURE.md](ARCHITECTURE.md)** — protocol notes, threading rules, rendering pipeline, and the
  hardware facts behind the constants.
- **[docs/GRACE7.md](docs/GRACE7.md)** — how requirements are tracked. Each one in `grace7/codes.xml` is tied
  to an invariant in a module header and proved by evidence records written during tests. Run the gate with
  `python3 scripts/grace7/regression_gate.py`.
- **[AUDIT.md](AUDIT.md)** — the pre-release stability and privacy audit.
- **[docs/design](docs/design)** — the design probes the look came from.

## Contributing

Issues and pull requests are welcome. Run `python3 scripts/grace7/regression_gate.py` before sending a PR; it
runs the tests and the requirement checks. For a bug with the device, include the model, the firmware version
from the window header, and what `akp03-cli --watch-input` prints.

## License

[MIT](LICENSE). The bundled fonts, [Doto](https://github.com/oliverlalan/Doto) and
[JetBrains Mono](https://github.com/JetBrains/JetBrainsMono), are under the SIL Open Font License 1.1; their
licences are in `Resources/Fonts/`.
