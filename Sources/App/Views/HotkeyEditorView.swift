// <module id="App.HotkeyEditorView" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Shared editor for a hotkey: modifier keys and key code.</purpose>
//   <map>
//     <symbol name="HotkeyEditorView">Shared modifier-toggles + keycode field editor for a `HotkeyAction`, used by</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core

/// Shared modifier-toggles + keycode field editor for a `HotkeyAction`, used by
/// `ButtonInspectorView`, `EncoderInspectorView`, and the multi-action step editor so the
/// hotkey-editing UI isn't duplicated across all three.
struct HotkeyEditorView: View {
    @Binding var keyCode: Int
    @Binding var command: Bool
    @Binding var shift: Bool
    @Binding var option: Bool
    @Binding var control: Bool
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FormLabel("Modifiers")
            HStack(spacing: 6) {
                Toggle("⌘ Cmd", isOn: $command).onChange(of: command) { _ in onChange() }
                Toggle("⌥ Opt", isOn: $option).onChange(of: option) { _ in onChange() }
                Toggle("⇧ Shift", isOn: $shift).onChange(of: shift) { _ in onChange() }
                Toggle("⌃ Ctrl", isOn: $control).onChange(of: control) { _ in onChange() }
            }
            .toggleStyle(.key)

            FormField("Key Code · Virtual") {
                TextField("0 = A, 8 = C", value: $keyCode, format: .number)
                    .textFieldStyle(.industrial)
                    .onChange(of: keyCode) { _ in onChange() }
            }
        }
    }
}
