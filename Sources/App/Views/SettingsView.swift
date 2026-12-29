// <module id="App.SettingsView" version="1.3.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>The configurator window: header with device flags, mockup with tabs, inspector.</purpose>
//   <context>The inspector's identity includes the active profile and page so it reloads after switches and after profiles load.</context>
//   <map>
//     <symbol name="SettingsView">public struct SettingsView: View {</symbol>
//   </map>
//   <invariant id="INV-R2-D03-C4FE636" checks="REQ-R2-D03" accepts="EXP-R2-D03" proof="profile.edit-rolled-back" logs="evidence" />
//   <changes>[v1.3.0 — R2-D03] [v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — identity logic moved to Core.ViewIdentity] [v1.2.0 — UNDO key, ⌘Z]</changes>
// </module>

import SwiftUI
import Core
import HID

public struct SettingsView: View {
    @ObservedObject var controller: DockController
    @State private var selection: SelectedElement? = .button(0)
    @State private var showingOBSSheet = false
    @State private var showingSetupSheet = false

    public init(controller: DockController) {
        self.controller = controller
    }

    /// The configurator's look; a change rebuilds the window so every token is read again.
    @AppStorage(IndustrialUI.appearanceKey) private var appearance = IndustrialUI.Appearance.dark.rawValue

    public var body: some View {
        VStack(spacing: 0) {
            // Permission Alert Banner if Accessibility not granted
            if !controller.isAccessibilityGranted {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                    Text("Accessibility permission is required for simulating keyboard shortcuts.")
                        .font(.caption)
                    Spacer()
                    Button("Grant Access...") {
                        StatusMonitor.requestAccessibilityPermissions()
                    }
                    .font(.caption)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.yellow.opacity(0.15))
            }

            // Last Error Banner (auto-clears a few seconds after appearing)
            if let error = controller.lastError {
                HStack {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundColor(.red)
                    Text(error)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button(action: { controller.lastError = nil }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                        if controller.lastError == error {
                            controller.lastError = nil
                        }
                    }
                }
            }

            header
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(IndustrialUI.bg)
                .overlay(Rectangle().fill(IndustrialUI.line).frame(height: 1), alignment: .bottom)

            // Layout C: profiles as tabs directly above the device they configure, device on
            // the left, inspector on the right. The profile list column is gone — a profile is
            // a property of the deck, so it sits on the deck.
            HStack(alignment: .top, spacing: 20) {
                RackBay {
                    VStack(spacing: 0) {
                        ProfileTabsView(controller: controller)
                        HStack {
                            // True facts about what is drawn below, in the chassis marking style.
                            MicroText("Chassis \(Int(DeckFaceLayout.faceWidth))×\(Int(DeckFaceLayout.faceHeight))mm · 6 LCD · 3 SW · 3 ENC")
                            Spacer()
                            MicroText("Select to inspect", color: IndustrialUI.orange)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .overlay(Rectangle().fill(IndustrialUI.line).frame(height: 1), alignment: .bottom)
                        VStack {
                            Spacer(minLength: 0)
                            DeckPreviewView(controller: controller, selection: $selection)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: 560, idealWidth: 620)

                RackBay {
                    inspector
                        .id(controller.inspectorRevision)
                }
                .frame(minWidth: 320, idealWidth: 380, maxWidth: 460)
            }
            .padding(20)
        }
        .background(IndustrialUI.bg)
        .id(appearance)
        .preferredColorScheme(IndustrialUI.colorScheme)
        .frame(minWidth: 960, minHeight: 600)
        .sheet(isPresented: $showingOBSSheet) {
            OBSConfigView(obsClient: controller.obsClient)
        }
        .sheet(isPresented: $showingSetupSheet) {
            SetupView(controller: controller)
        }

    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                MicroText("AKP03Dock · Configurator")
                Text("AKP03 DOCK")
                    .font(AppFonts.dot(22, weight: .black))
                    .tracking(1.8)
                    .foregroundColor(IndustrialUI.ink)
            }

            // Every flag and field is live state, never decoration.
            StatusFlagsView(
                flags: [
                    StatusFlag("HID", on: controller.isConnected),
                    StatusFlag("AWAKE", on: controller.isConnected && !controller.isSleeping),
                    StatusFlag("AX", on: controller.isAccessibilityGranted),
                    StatusFlag("OBS", on: controller.obsClient.isConnected),
                ],
                trailing: deviceFields
            )

            Spacer()

            DotLevelView(value: $controller.brightness) {
                controller.setBrightness(controller.brightness)
            }
            .disabled(!controller.isConnected)
            .opacity(controller.isConnected ? 1 : 0.4)
            .help("Display brightness")

            HStack(spacing: 6) {
                headerKey(controller.isSleeping ? "WAKE" : "SLEEP") { controller.toggleSleep() }
                    .disabled(!controller.isConnected)
                headerKey(controller.undoCount > 0 ? "UNDO \(controller.undoCount)" : "UNDO") { controller.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(controller.undoCount == 0)
                    .help("Undo the last change to this profile (⌘Z)")
                headerKey("REDRAW") { controller.renderCurrentPage() }
                    .disabled(!controller.isConnected)
                headerKey("OBS") { showingOBSSheet = true }

                headerKey("SETUP") { showingSetupSheet = true }
            }
        }
    }

    /// Model, firmware and USB IDs of the attached deck. The protocol is reverse-engineered
    /// and firmware-dependent, so these are the first facts any bug report needs.
    private var deviceFields: [String] {
        guard controller.isConnected, let model = controller.detectedModel else { return ["NO DEVICE"] }
        var fields = [model.description.replacingOccurrences(of: "AJAZZ ", with: "")]
        if let fw = controller.firmwareVersion { fields.append("FW \(fw)") }
        fields.append(String(format: "VID %04X PID %04X", model.vendorID, model.productID))
        return fields
    }

    private func headerKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFonts.label(9.5, weight: .bold))
                .tracking(0.6)
                .foregroundColor(IndustrialUI.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.panelHi))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(IndustrialUI.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Inspector


    @ViewBuilder
    private var inspector: some View {
        if let sel = selection {
            switch sel {
            case .button(let btnIdx):
                // `.id()` forces SwiftUI to fully destroy and recreate this view
                // (fresh `@State`, fresh closures) per button rather than reusing
                // the same instance in place — reusing in place left `.onChange`
                // closures capturing a stale `buttonIndex` from the previously
                // selected button, which corrupted whichever button was clicked
                // next with the previous one's data.
                ButtonInspectorView(controller: controller, buttonIndex: btnIdx)
                    .id(ViewIdentity.inspector(control: "button-\(btnIdx)", profile: controller.activeProfile,
                                               pageLoaded: controller.activePage != nil))
            case .encoder(let encIdx):
                EncoderInspectorView(controller: controller, encoderIndex: encIdx)
                    .id(ViewIdentity.inspector(control: "encoder-\(encIdx)", profile: controller.activeProfile,
                                               pageLoaded: controller.activePage != nil))
            }
        } else {
            Text("SELECT A KEY OR KNOB ON THE DEVICE")
                .font(AppFonts.label(10, weight: .semibold))
                .foregroundColor(IndustrialUI.dim)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
