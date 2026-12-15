// <module id="App.HotkeyEditorView" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Shared editor for a hotkey: record it by pressing it, or set modifiers and key code by hand.</purpose>
//   <context>Recording uses a local key-down monitor, so it only sees keys while the configurator is the key window, and swallows the recorded press so it does not also act in the window. Escape alone cancels; to bind Escape itself, set it by hand.</context>
//   <map>
//     <symbol name="HotkeyEditorView">Shared modifier-toggles + keycode field editor for a `HotkeyAction`, used by</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — record by pressing, readable readout]</changes>
// </module>

import SwiftUI
import AppKit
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

    @State private var recording = false
    @State private var monitor: Any?

    private var current: HotkeyAction {
        HotkeyAction(keyCode: keyCode, command: command, shift: shift, option: option, control: control)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FormLabel("Shortcut")
            HStack(spacing: 8) {
                // The readout is the shortcut as macOS menus write it, in the dot-matrix face.
                Text(recording ? "PRESS KEYS…" : KeyNames.describe(current))
                    .font(recording ? AppFonts.label(11, weight: .bold) : AppFonts.dot(20, weight: .black))
                    .foregroundColor(recording ? IndustrialUI.orange : IndustrialUI.ink)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.field))
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(recording ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1))
                Button(recording ? "Cancel" : "Record") { recording ? stopRecording() : startRecording() }
                    .buttonStyle(.industrial)
            }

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
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Escape on its own cancels; with a modifier it is recorded like any other key.
            if event.keyCode == 53, flags.intersection([.command, .shift, .option, .control]).isEmpty {
                stopRecording()
                return nil
            }
            keyCode = Int(event.keyCode)
            command = flags.contains(.command)
            shift = flags.contains(.shift)
            option = flags.contains(.option)
            control = flags.contains(.control)
            stopRecording()
            onChange()
            return nil  // swallow it: the recorded press must not also act in the window
        }
    }

    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }
}
