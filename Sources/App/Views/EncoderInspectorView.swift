// <module id="App.EncoderInspectorView" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Inspector for a knob: rotate left/right and press actions.</purpose>
//   <map>
//     <symbol name="EncoderInspectorView">public struct EncoderInspectorView: View {</symbol>
//     <symbol name="ActionSelectorBox">struct ActionSelectorBox: View {</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core
import HID

public struct EncoderInspectorView: View {
    @ObservedObject var controller: DockController
    let encoderIndex: Int
    
    @State private var pressAction: Action = .none
    @State private var clockwiseAction: Action = .none
    @State private var counterClockwiseAction: Action = .none
    /// Names of the preset modes switched on, in preset order.
    @State private var modeNames: [String] = []
    @State private var mainName: String = ""
    
    public init(controller: DockController, encoderIndex: Int) {
        self.controller = controller
        self.encoderIndex = encoderIndex

        // Seed `@State` from the model in `init` rather than `.onAppear`: this view is
        // recreated fresh per encoder (see `.id(encIdx)` at its call site in SettingsView), and
        // `ActionSelectorBox` below reads `pressAction`/`clockwiseAction`/`counterClockwiseAction`
        // via `@Binding` in its OWN `.onAppear`. SwiftUI doesn't guarantee that a child's
        // `.onAppear` runs after a parent's `.onAppear` has finished mutating `@State` that
        // feeds the child's binding, so loading here — before `body` is ever evaluated —
        // avoids a race where the child reads the pre-load default instead of the real value.
        let config = controller.activePage?.encoders[encoderIndex]
        self._pressAction = State(initialValue: config?.pressAction ?? .none)
        self._clockwiseAction = State(initialValue: config?.clockwiseAction ?? .none)
        self._counterClockwiseAction = State(initialValue: config?.counterClockwiseAction ?? .none)
        self._modeNames = State(initialValue: (config?.modes ?? []).map(\.name))
        self._mainName = State(initialValue: config?.name ?? "")
    }

    /// This knob's real action codes, as measured on hardware. These were literals reading
    /// 0x51 / 0x52 / 0x35 on every knob — 0x52 isn't a code the device sends at all, and the
    /// other two belong only to the large knob.
    private var encoderCodes: (clockwise: String, counterClockwise: String, press: String) {
        guard let id = EncoderID(rawValue: UInt8(encoderIndex)) else { return ("—", "—", "—") }
        return (hexCode(id.clockwiseCode), hexCode(id.counterClockwiseCode), hexCode(id.pressCode))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Hardware Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(encoderIndex == 0 ? "ENC-01" : (encoderIndex == 1 ? "ENC-02" : "ENC-03"))
                                .font(AppFonts.label(15, weight: .bold))
                                .foregroundColor(IndustrialUI.ink)

                            Text(encoderIndex == 0 ? "MASTER DIAL · ⌀34.3mm" : "DETENT DIAL · ⌀18mm")
                                .font(AppFonts.label(9, weight: .semibold))
                                .foregroundColor(IndustrialUI.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 3)
                                        .stroke(IndustrialUI.orange.opacity(0.4), lineWidth: 1)
                                        .background(IndustrialUI.orange.opacity(0.1))
                                )
                        }

                        Text("Infinite rotary encoder with mechanical click switch")
                            .font(AppFonts.mono(10))
                            .foregroundColor(IndustrialUI.dim)
                    }

                    Spacer()

                    Menu {
                        Button("Volume Control") { applyVolumePreset() }
                        Button("Scroll Wheel") { applyScrollPreset() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 9))
                            Text("PRESETS")
                                .font(AppFonts.label(9, weight: .bold))
                        }
                        .foregroundColor(IndustrialUI.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(IndustrialUI.panelHi)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(IndustrialUI.line, lineWidth: 1))
                        .cornerRadius(4)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                // Clockwise Action
                ActionSelectorBox(title: "Turn Clockwise (→)", subtitle: "CODE \(encoderCodes.clockwise)", encoderIndex: encoderIndex, action: $clockwiseAction) {
                    save()
                }

                // Counter-Clockwise Action
                ActionSelectorBox(title: "Turn Counter-Clockwise (←)", subtitle: "CODE \(encoderCodes.counterClockwise)", encoderIndex: encoderIndex, action: $counterClockwiseAction) {
                    save()
                }

                // Press Action
                if modeNames.isEmpty {
                    ActionSelectorBox(title: "Knob Press (Click)", subtitle: "CODE \(encoderCodes.press)", encoderIndex: encoderIndex, action: $pressAction) {
                        save()
                    }
                }

                // Modes: the press steps through them, and the key above shows which one is on.
                ChassisCard(title: "Knob Modes", subtitle: modeNames.isEmpty ? "OFF" : "\(modeNames.count + 1) MODES") {
                    SolderPadView(label: "PRESS → NEXT_MODE", code: "CODE \(encoderCodes.press)", isConnected: !modeNames.isEmpty)
                    FormField("Extra Modes") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(KnobMode.presets.map(\.name), id: \.self) { name in
                                Toggle(name, isOn: Binding(
                                    get: { modeNames.contains(name) },
                                    set: { on in
                                        var set = Set(modeNames)
                                        if on { set.insert(name) } else { set.remove(name) }
                                        modeNames = KnobMode.presets.map(\.name).filter(set.contains)
                                        save()
                                    }))
                                .toggleStyle(.key)
                            }
                        }
                    }
                    if !modeNames.isEmpty {
                        FormField("Mode 1 Name (the turn actions above)") {
                            TextField("MAIN", text: $mainName)
                                .textFieldStyle(.industrial)
                                .onChange(of: mainName) { _ in save() }
                        }
                    }
                    Text(modeNames.isEmpty
                         ? "Switch on extra modes to make the press step through them. The key above the knob shows the mode for a moment."
                         : "Pressing the knob now steps \(([mainName.isEmpty ? "MAIN" : mainName.uppercased()] + modeNames).joined(separator: " → ")) and back. The press action is replaced while modes are on.")
                        .font(AppFonts.mono(9.5))
                        .foregroundColor(IndustrialUI.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding()
        }
    }

    private func save() {
        let config = EncoderConfig(
            pressAction: pressAction,
            clockwiseAction: clockwiseAction,
            counterClockwiseAction: counterClockwiseAction,
            modes: modeNames.isEmpty ? nil : KnobMode.presets.filter { modeNames.contains($0.name) },
            name: mainName.isEmpty ? nil : mainName.uppercased()
        )
        controller.updateEncoderConfig(at: encoderIndex, config: config)
    }
    
    /// Turns the knob into a scroll wheel: rotation scrolls, pressing it middle-clicks —
    /// which is what the wheel on a real mouse does when you push it in.
    ///
    /// Direction mapping follows a physical wheel rather than the screen: turning clockwise
    /// (away from you, like rolling a wheel forward) sends `.up`. macOS then applies the
    /// user's "Natural scrolling" preference on top, exactly as it does for real hardware.
    private func applyScrollPreset() {
        clockwiseAction = .mouse(.scroll(direction: .up, amount: 3))
        counterClockwiseAction = .mouse(.scroll(direction: .down, amount: 3))
        pressAction = .mouse(.click(button: .middle, clickCount: 1))
        save()
    }

    private func applyVolumePreset() {
        clockwiseAction = .mediaControl(.volumeUp)
        counterClockwiseAction = .mediaControl(.volumeDown)
        pressAction = .mediaControl(.mute)
        save()
    }
}

// MARK: - Subcomponent: Action Selector Box

struct ActionSelectorBox: View {
    let title: String
    let subtitle: String
    let encoderIndex: Int
    @Binding var action: Action
    let onSave: () -> Void

    @State private var selectedType: String = "None"
    @State private var mediaCmd: MediaAction = .volumeUp
    @State private var hotkeyCode: Int = 0
    @State private var cmdKey: Bool = false
    @State private var shiftKey: Bool = false
    @State private var optKey: Bool = false
    @State private var ctrlKey: Bool = false
    @State private var shellCmd: String = ""
    @State private var mouseFields = MouseActionFields()

    /// Guards against `updateAction()` (and its `onSave()` call) running as a side effect of
    /// `syncState()` programmatically restoring `@State` from `onAppear` — each restored
    /// property has an `.onChange` that calls `updateAction()`, which would otherwise trigger
    /// a redundant (and, if ever mid-restoration, incomplete/stale) save right after load.
    @State private var isSyncing = false
    
    var body: some View {
        ChassisCard(title: title, subtitle: subtitle) {
            SolderPadView(label: "TRIGGER PIN", code: selectedType.uppercased(), isConnected: selectedType != "None")

            SegmentGrid(["None", "Media", "Hotkey", "Mouse", "Shell"], selection: $selectedType,
                        columns: 5) { $0 }
            .onChange(of: selectedType) { _ in updateAction() }
            
            switch selectedType {
            case "Media":
                MediaActionGrid(selection: $mediaCmd)
                .onChange(of: mediaCmd) { _ in updateAction() }
                
            case "Hotkey":
                HotkeyEditorView(
                    keyCode: $hotkeyCode,
                    command: $cmdKey,
                    shift: $shiftKey,
                    option: $optKey,
                    control: $ctrlKey,
                    onChange: updateAction
                )

            case "Mouse":
                MouseActionEditorView(
                    kind: $mouseFields.kind,
                    scrollDirection: $mouseFields.scrollDirection,
                    scrollAmount: $mouseFields.scrollAmount,
                    clickButton: $mouseFields.clickButton,
                    clickCount: $mouseFields.clickCount,
                    onChange: updateAction
                )

            case "Shell":
                TextField("Command", text: $shellCmd)
                    .textFieldStyle(.industrial)
                    .onChange(of: shellCmd) { _ in updateAction() }
                
            default:
                EmptyView()
            }
        }
        .industrialPanelDefaults()
        .onAppear {
            syncState()
        }
    }

    private func syncState() {
        isSyncing = true
        defer {
            // See `isSyncing`'s doc comment: `.onChange` handlers fire on the next SwiftUI
            // update cycle, so the guard must outlive this synchronous function.
            DispatchQueue.main.async { isSyncing = false }
        }

        switch action {
        case .none:
            selectedType = "None"
        case .mediaControl(let media):
            selectedType = "Media"
            mediaCmd = media
        case .hotkey(let hk):
            selectedType = "Hotkey"
            hotkeyCode = hk.keyCode
            cmdKey = hk.command
            shiftKey = hk.shift
            optKey = hk.option
            ctrlKey = hk.control
        case .mouse(let mouseAction):
            selectedType = "Mouse"
            mouseFields = MouseActionFields(mouseAction)
        case .shellCommand(let cmd):
            selectedType = "Shell"
            shellCmd = cmd
        default:
            selectedType = "None"
        }
    }
    
    private func updateAction() {
        guard !isSyncing else { return }

        switch selectedType {
        case "Media":
            action = .mediaControl(mediaCmd)
        case "Hotkey":
            action = .hotkey(HotkeyAction(keyCode: hotkeyCode, command: cmdKey, shift: shiftKey, option: optKey, control: ctrlKey))
        case "Mouse":
            action = .mouse(mouseFields.action)
        case "Shell":
            action = .shellCommand(command: shellCmd)
        default:
            action = .none
        }
        onSave()
    }
}
