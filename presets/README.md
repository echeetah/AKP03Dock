# Presets

Ready-made profiles. Import one with the **+** next to the profile tabs → **Import Profile…**.
Importing assigns a fresh identity, so the same file can be imported more than once without
overwriting anything.

Import also drops the app link, so two profiles never claim the same app. To make an imported
preset switch on by itself, open the profile's **⋯** → **Choose App…**.

## DaVinci Resolve.json

Made for `com.blackmagic-design.DaVinciResolve` (link it with **⋯ → Choose App…** after import).
Three screens, switched by the round side
buttons (left → Edit, middle → Tools, right → Color) instead of folder keys, so no key is spent
on navigation. The knobs are identical on every screen.

**Screen 1 — Edit**

| Key | Action | Shortcut |
|---|---|---|
| Trim L | Ripple start to playhead (Premiere's `Q`) | `⌘⇧[` |
| Trim R | Ripple end to playhead (Premiere's `W`) | `⌘⇧]` |
| Cut | Split clip at playhead | `⌘B` |
| Ripple | Ripple delete | `⇧⌫` |
| Undo | Undo — *hold* for Redo | `⌘Z` / `⇧⌘Z` |
| In | Mark In — *hold* for Mark Out | `I` / `O` |

Cut sits in the right-hand column deliberately: it is the most-used key and the one nearest the
large knob the left hand rests on.

**Screen 2 — Tools:** Selection mode (`A`), Blade mode (`B`), Snapping (`N`), Mark In (`I`),
Mark Out (`O`), Copy (`⌘C`, *hold* for Paste `⌘V`).

**Screen 3 — Color**

| Key | Action | Shortcut |
|---|---|---|
| Still | Grab still | `⌥⌘G` |
| Grade −2 | Apply grade from two clips prior | `-` |
| Grade −1 | Apply grade from one clip prior | `=` |
| Node + | Add serial node | `⌥S` |
| Node Off | Enable/disable current node | `⌘D` |
| Bypass | Bypass all grades | `⇧D` |

Grade −1 sits next to the large knob, in the same place as Cut on screen 1. The colour shortcuts
are Resolve's stock bindings; check them in **Keyboard Customization** if one misfires.

**Side buttons (every screen):** Edit, Tools, Color. Play/Pause is on the large knob's press.

**Encoders (every screen):**

| Knob | Turn | Press |
|---|---|---|
| Large | Playhead, one frame per detent (`←` / `→`) | Play/Pause |
| Small left | Timeline zoom (`⌘-` / `⌘=`) | Zoom to fit (`⇧Z`) |
| Small right | Pans the timeline view — horizontal scroll | Add marker (`M`) |

The small right knob sends **horizontal scroll**, not keystrokes. Resolve has no shortcut for
panning the timeline view, and the obvious keyboard stand-in — previous/next edit point
(`↑`/`↓`) — moves the playhead rather than the view, so on a timeline with few cuts it jumps
straight to the end of the clip. The trade-off is that scroll goes wherever the pointer is: keep
it over the timeline.

### Ripple vs Resize — the trap

Resolve has **two** families of trim-to-playhead commands and they look identical in a shortcut
list:

- **Trim › Resize › Start/End to Playhead** — trims the clip and **leaves a gap**.
- **Trim › Ripple › Start/End to Playhead** — trims and closes the gap. This is what Premiere's
  `Q` and `W` do, and what this preset uses.

`⇧[` / `⇧]` are the *Resize* pair. The ripple pair needs `⌘` as well. Several published shortcut
lists give `⇧[` for "ripple trim start", which is how this preset shipped wrong the first time;
the symptom is a gap left exactly where you trimmed.

Resolve does not expose menu shortcuts through the Accessibility API — it is a Qt app that draws
its own menus, and `AXMenuItemCmdChar` comes back nil — so the menu cannot be queried for the
answer. The menu *paths* above can be, and are how the two families were told apart.

### Where the shortcuts came from

These are DaVinci Resolve's **stock** bindings, cross-checked across three references. Worth
knowing if they ever stop working:

- Resolve can be switched to a Premiere Pro, Final Cut or Avid keyboard preset, which changes
  everything. A machine using one has entries in
  `~/Library/Preferences/Blackmagic Design/DaVinci Resolve/keyboard.preset.xml`; an empty file
  there means stock bindings.
- One widely-copied source gives `⌘\` for Split Clip. Two others give `⌘B`, and `⌘B` is what
  this preset uses.
- Anything that misfires can be checked against Resolve's own
  **DaVinci Resolve → Keyboard Customization** panel, which is the only authority that matters.

## Premiere Pro.json

Same layout idea as the Resolve preset: two screens switched by the round buttons, the cut next to
the large knob, identical knobs on both screens.

- **Edit:** Trim L `Q` (ripple trim previous edit to playhead), Trim R `W`, Cut `⌘K` (add edit),
  Extract `'`, Undo `⌘Z` (*hold* Redo `⇧⌘Z`), In `I` (*hold* Out `O`).
- **Tools:** Select `V`, Razor `C`, Ripple edit `B`, Track select forward `A`, Lift `;`, Export `⌘M`.
- **Knobs:** large — frame step `←`/`→`, press play `Space`; small left — zoom `=`/`-`, press zoom
  to fit `\`; small right — pan the timeline (horizontal scroll), press marker `M`.

The bundle id is `com.adobe.PremierePro.26`. Adobe changes it every year, so after importing, link the
preset to your version with **⋯ → Choose App…**.

## OBS Studio.json

Uses the app's own OBS WebSocket actions, so it needs **OBS** set up in the app (the **OBS** key in
the window header), not hotkeys in OBS.

- Keys: Record, Stream, Mic mute (`Mic/Aux`), Scene 1 (`Scene`), Scene 2 (`Scene 2`), Desktop audio
  mute (`Desktop Audio`). Rename the scenes and sources in the inspector to match yours.
- Round buttons: play/pause, volume down, volume up. Large knob: system volume, press to mute.

## Figma.json

- Keys: Move `V`, Frame `F`, Rectangle `R`, Text `T`, Group `⌘G` (*hold* ungroup `⇧⌘G`),
  Create component `⌥⌘K`.
- Round buttons: Undo, Redo, Duplicate `⌘D`.
- Knobs: large — zoom `⌘=`/`⌘-`, press zoom to fit `⇧1`; small left — pan vertically, press 100 %
  `⇧0`; small right — pan sideways, press zoom to selection `⇧2`.

## Ableton Live.json

- Keys: Play `Space`, Arrangement record `F9`, Split `⌘E`, Duplicate `⌘D`, Consolidate `⌘J`,
  Session/Arrangement view `Tab`.
- Round buttons: Undo, Loop selection `⌘L`, back `←`.
- Knobs: large — nudge `←`/`→`, press play; small left — zoom `=`/`-`, press zoom to selection `Z`;
  small right — scroll the arrangement, press to switch view.

## Making presets

`make_presets.py` writes every preset except DaVinci Resolve, which was made in the app and exported.
`testPresetsImportAndUseRealSymbols` imports every file here and checks every SF Symbol name.

## Zoom.json

- **MIC** (key 1) shows the microphone: live or muted where the Mac can read it, otherwise in use or
  idle. Many audio interfaces (an Audient iD4, for one) have no software mute, so nothing can mute
  them system-wide. Pressing it sends Zoom's own mute `⇧⌘A`, which works with any input. Devices that
  do have a software mute can use the **Mic Mute** action instead, which mutes every app at once.
- **CAM** (key 2) shows whether any app is using a camera; pressing it sends Zoom's video toggle `⇧⌘V`.
- Share `⇧⌘S`, Chat `⇧⌘H`, Raise hand `⌥Y`, Leave `⌘W`.
- Round buttons: speaker/gallery `⇧⌘W`, full screen `⇧⌘F`, mini window `⇧⌘M`. Large knob: system
  volume, shown on the top-right key while it turns.
