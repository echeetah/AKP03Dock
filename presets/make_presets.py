#!/usr/bin/env python3
"""Writes the app presets in presets/ (DaVinci Resolve.json is kept as made by hand).

Run:  python3 presets/make_presets.py
Shortcuts are each program's stock bindings. testPresetsDecode checks that every file in
presets/ loads in the app, so a typo in the format fails the tests, not an import.
"""
import json, os, uuid

HERE = os.path.dirname(os.path.abspath(__file__))
K = {c: i for i, c in enumerate("ASDFHGZXCV")}  # 0..9
K.update({"B": 11, "Q": 12, "W": 13, "E": 14, "R": 15, "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20,
          "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30,
          "O": 31, "U": 32, "[": 33, "I": 34, "P": 35, "RET": 36, "L": 37, "J": 38, "'": 39, "K": 40,
          ";": 41, "\\": 42, ",": 43, "/": 44, "N": 45, "M": 46, ".": 47, "TAB": 48, "SPACE": 49,
          "DEL": 51, "ESC": 53, "F9": 101, "LEFT": 123, "RIGHT": 124, "DOWN": 125, "UP": 126})

def hk(key, cmd=False, shift=False, opt=False, ctrl=False):
    return {"hotkey": {"_0": {"keyCode": K[key], "command": cmd, "shift": shift, "option": opt, "control": ctrl}}}

def scroll(direction, amount=5):
    return {"mouse": {"_0": {"scroll": {"direction": direction, "amount": amount}}}}

def obs(case, **arg):
    return {"obs": {"_0": {case: arg}}}

def key(title, symbol, action, hold=None):
    k = {"title": title, "imageSource": {"sfSymbol": {"name": symbol}}, "action": action}
    if hold: k["longPressAction"] = hold
    return k

def side(*keys):
    return {str(6 + i): dict(k, imageSource={"generated": {"color": {"r": 0, "g": 0, "b": 0}}}) for i, k in enumerate(keys)}

def page_switches(names):
    return side(*[{"title": n, "action": {"switchPage": {"pageIndex": i}}} for i, n in enumerate(names)])

def knob(cw, ccw, press):
    return {"clockwiseAction": cw, "counterClockwiseAction": ccw, "pressAction": press}

def profile(name, app, pages):
    out = []
    for title, keys, sides, knobs in pages:
        buttons = {str(i): k for i, k in enumerate(keys)}
        buttons.update(sides)
        out.append({"id": str(uuid.uuid4()).upper(), "name": title, "buttons": buttons,
                    "encoders": {str(i): e for i, e in enumerate(knobs)}})
    return {"id": str(uuid.uuid4()).upper(), "name": name, "appBundleIdentifier": app, "currentPageIndex": 0,
            "createdAt": "2026-12-15T00:00:00Z", "modifiedAt": "2026-12-15T00:00:00Z", "pages": out}

def write(name, data):
    with open(os.path.join(HERE, f"{name}.json"), "w") as f:
        json.dump(data, f, indent=2, sort_keys=True, ensure_ascii=False)
        f.write("\n")

# --- Premiere Pro: same layout idea as the Resolve preset (cut next to the big knob).
timeline = [knob(hk("RIGHT"), hk("LEFT"), hk("SPACE")),          # big knob: frame step, press play
            knob(hk("="), hk("-"), hk("\\")),                   # zoom, press zoom to fit
            knob(scroll("right"), scroll("left"), hk("M"))]     # pan, press marker
write("Premiere Pro", profile("Premiere Pro", "com.adobe.PremierePro.26", [
    ("Edit", [key("Trim L", "arrow.left.to.line", hk("Q")),
              key("Trim R", "arrow.right.to.line", hk("W")),
              key("Cut", "scissors", hk("K", cmd=True)),
              key("Extract", "delete.left", hk("'")),
              key("Undo", "arrow.uturn.backward", hk("Z", cmd=True), hold=hk("Z", cmd=True, shift=True)),
              key("In", "arrow.right.to.line.compact", hk("I"), hold=hk("O"))],
     page_switches(["Edit", "Tools"]), timeline),
    ("Tools", [key("Select", "cursorarrow", hk("V")),
               key("Razor", "scissors.circle", hk("C")),
               key("Ripple", "arrow.left.and.right", hk("B")),
               key("Track", "arrow.forward.to.line", hk("A")),
               key("Lift", "arrow.up.square", hk(";")),
               key("Export", "square.and.arrow.up", hk("M", cmd=True))],
     page_switches(["Edit", "Tools"]), timeline),
]))

# --- OBS Studio: uses the app's own OBS WebSocket actions, not hotkeys.
write("OBS Studio", profile("OBS Studio", "com.obsproject.obs-studio", [
    ("Stream", [key("Record", "record.circle", obs("toggleRecord")),
                key("Stream", "antenna.radiowaves.left.and.right", obs("toggleStream")),
                key("Mic", "mic.slash.fill", obs("toggleAudioMute", sourceName="Mic/Aux")),
                key("Scene 1", "1.square", obs("switchScene", sceneName="Scene")),
                key("Scene 2", "2.square", obs("switchScene", sceneName="Scene 2")),
                key("Desktop", "speaker.slash.fill", obs("toggleAudioMute", sourceName="Desktop Audio"))],
     side({"title": "Play", "action": {"mediaControl": {"_0": "playPause"}}},
          {"title": "Vol -", "action": {"mediaControl": {"_0": "volumeDown"}}},
          {"title": "Vol +", "action": {"mediaControl": {"_0": "volumeUp"}}}),
     [knob({"mediaControl": {"_0": "volumeUp"}}, {"mediaControl": {"_0": "volumeDown"}}, {"mediaControl": {"_0": "mute"}}),
      knob({"none": {}}, {"none": {}}, {"none": {}}), knob({"none": {}}, {"none": {}}, {"none": {}})]),
]))

# --- Figma: tools on the keys, zoom and pan on the knobs.
write("Figma", profile("Figma", "com.figma.Desktop", [
    ("Design", [key("Move", "cursorarrow", hk("V")),
                key("Frame", "number", hk("F")),
                key("Rect", "rectangle", hk("R")),
                key("Text", "textformat", hk("T")),
                key("Group", "square.on.square", hk("G", cmd=True), hold=hk("G", cmd=True, shift=True)),
                key("Component", "diamond", hk("K", cmd=True, opt=True))],
     side({"title": "Undo", "action": hk("Z", cmd=True)},
          {"title": "Redo", "action": hk("Z", cmd=True, shift=True)},
          {"title": "Dup", "action": hk("D", cmd=True)}),
     [knob(hk("=", cmd=True), hk("-", cmd=True), hk("1", shift=True)),   # zoom, press zoom to fit
      knob(scroll("down"), scroll("up"), hk("0", shift=True)),            # pan vertically, press 100 %
      knob(scroll("right"), scroll("left"), hk("2", shift=True))]),       # pan sideways, press zoom to selection
]))

# --- Ableton Live: transport and arrangement editing.
write("Ableton Live", profile("Ableton Live", "com.ableton.live", [
    ("Arrange", [key("Play", "playpause.fill", hk("SPACE")),
                 key("Record", "record.circle", hk("F9")),
                 key("Split", "scissors", hk("E", cmd=True)),
                 key("Duplicate", "plus.square.on.square", hk("D", cmd=True)),
                 key("Consolidate", "rectangle.compress.vertical", hk("J", cmd=True)),
                 key("View", "rectangle.split.2x1", hk("TAB"))],
     side({"title": "Undo", "action": hk("Z", cmd=True)},
          {"title": "Loop", "action": hk("L", cmd=True)},
          {"title": "Back", "action": hk("LEFT")}),
     [knob(hk("RIGHT"), hk("LEFT"), hk("SPACE")),
      knob(hk("="), hk("-"), hk("Z")),                                   # zoom, press zoom to selection
      knob(scroll("right"), scroll("left"), hk("TAB"))]),
]))
# --- Zoom: the mic key sends Zoom's own mute (works with every input device); its MIC image
# shows the system state — live/muted where the Mac can read it, in use/idle where it cannot
# (many audio interfaces). CAM shows whether any app has the camera.
def widget_key(title, widget, action, hold=None):
    k = {"title": None, "imageSource": {"dynamicWidget": {"_0": widget}}, "action": action}
    if hold: k["longPressAction"] = hold
    return k

write("Zoom", profile("Zoom", "us.zoom.xos", [
    ("Meeting", [widget_key(None, "Microphone", hk("A", cmd=True, shift=True)),
                 widget_key(None, "Camera", hk("V", cmd=True, shift=True)),
                 key("Share", "rectangle.on.rectangle", hk("S", cmd=True, shift=True)),
                 key("Chat", "bubble.left.fill", hk("H", cmd=True, shift=True)),
                 key("Hand", "hand.raised.fill", hk("Y", opt=True)),
                 key("Leave", "phone.down.fill", hk("W", cmd=True))],
     side({"title": "View", "action": hk("W", cmd=True, shift=True)},
          {"title": "Full", "action": hk("F", cmd=True, shift=True)},
          {"title": "Mini", "action": hk("M", cmd=True, shift=True)}),
     [knob({"mediaControl": {"_0": "volumeUp"}}, {"mediaControl": {"_0": "volumeDown"}}, {"mediaControl": {"_0": "mute"}}),
      knob({"none": {}}, {"none": {}}, {"none": {}}), knob({"none": {}}, {"none": {}}, {"none": {}})]),
]))

print("presets written")
