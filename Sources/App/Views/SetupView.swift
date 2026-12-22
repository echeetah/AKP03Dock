// <module id="App.SetupView" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>App preferences: idle sleep, appearance, icon dither, launch at login, boot logo.</purpose>
//   <map>
//     <symbol name="SetupView">App-level settings, in the same sheet frame as everything else. Replaces a system pop-up</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — appearance: dark, light, system]</changes>
// </module>

import SwiftUI
import Core
import ServiceManagement

/// App-level settings, in the same sheet frame as everything else. Replaces a system pop-up
/// menu, which could not be drawn in the industrial style and hid these choices one click deep.
struct SetupView: View {
    @ObservedObject var controller: DockController
    @Environment(\.dismiss) private var dismiss

    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    @State private var idleSleepMinutes: Int = SettingsStore.shared.idleSleepMinutes
    @State private var ditherStyle: DitherStyle = SettingsStore.shared.ditherStyle
    @State private var copiedDiagnostics = false
    @State private var allowUntested = SettingsStore.shared.allowUntestedDevices
    @State private var checkUpdates = UpdateChecker.shared.isEnabled

    @AppStorage(IndustrialUI.appearanceKey) private var appearance = IndustrialUI.Appearance.dark.rawValue

    var body: some View {
        SheetChrome(micro: "AKP03Dock · Preferences", title: "Setup") {
            Button("Done") { dismiss() }
                .buttonStyle(.industrialPrimary)
                .keyboardShortcut(.defaultAction)
        } content: {
            VStack(alignment: .leading, spacing: 18) {
                // Blanks the deck when the *deck* goes untouched, independently of whether the
                // Mac is idle. The next press wakes it without firing that key's action.
                FormField("Sleep When Idle") {
                    SegmentGrid([0, 5, 15, 30, 60], selection: $idleSleepMinutes, columns: 5) {
                        $0 == 0 ? "Never" : $0 == 60 ? "1 h" : "\($0) min"
                    }
                    .onChange(of: idleSleepMinutes) { newValue in
                        SettingsStore.shared.idleSleepMinutes = newValue
                        controller.refreshIdleTimer()
                    }
                }

                FormField("Appearance") {
                    SegmentGrid(IndustrialUI.Appearance.allCases.map(\.rawValue), selection: $appearance, columns: 3) {
                        IndustrialUI.Appearance(rawValue: $0)?.label ?? $0
                    }
                }

                FormField("Icon Dither") {
                    SegmentGrid(DitherStyle.allCases, selection: $ditherStyle, columns: 2) { $0.displayName }
                        .onChange(of: ditherStyle) { newValue in
                            SettingsStore.shared.ditherStyle = newValue
                            controller.ditherStyleDidChange()
                        }
                }

                FormField("System") {
                    Toggle("Launch at Login", isOn: $launchAtLogin)
                        .toggleStyle(.key)
                        .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
                    Toggle("Check for Updates Daily", isOn: $checkUpdates)
                        .toggleStyle(.key)
                        .onChange(of: checkUpdates) { UpdateChecker.shared.isEnabled = $0 }
                }

                FormField("Boot Logo · 320×240") {
                    HStack {
                        FormNote("Shown on the deck while it powers up.")
                        Spacer()
                        Button("Choose Image…") { chooseBootLogo() }
                            .disabled(!controller.isConnected)
                    }
                }

                // Other decks of the same family: same input codes, image size and rotation
                // taken from opendeck-akp03, never checked here.
                FormField("Devices") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Allow Untested Models", isOn: $allowUntested)
                            .toggleStyle(.key)
                            .onChange(of: allowUntested) { controller.setAllowUntestedDevices($0) }
                        FormNote("Mirabox N3, Soomfon SE, Mars Gaming MSD-TWO, TreasLin N3, Redragon SS-551, AKP03E 1002. If yours works, or the keys look wrong, please open an issue with Copy Diagnostics.")
                    }
                }

                // For bug reports: versions, the deck and the recent log, nothing personal.
                FormField("Diagnostics") {
                    HStack {
                        FormNote(copiedDiagnostics ? "Copied. Paste it into a GitHub issue."
                                 : "Versions, the deck and the recent log. No profiles or names.")
                        Spacer()
                        Button("Copy Diagnostics") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(controller.diagnostics(), forType: .string)
                            copiedDiagnostics = true
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 420)
        .id(appearance)
    }

    private func chooseBootLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an image to upload as the device's boot logo (240x320)."
        if panel.runModal() == .OK, let url = panel.url {
            controller.setBootLogo(fileURL: url)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            controller.lastError = "Failed to \(enabled ? "enable" : "disable") launch at login: \(error.localizedDescription)"
            // Revert the toggle to reflect the actual registration state.
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
