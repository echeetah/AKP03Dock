// <module id="App.MenuBarPopover" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>The menu bar panel: page readout, live key strip, profiles, pages, brightness, commands.</purpose>
//   <map>
//     <symbol name="MenuBarPopover">The menu bar popover: a small front panel for the deck, in place of a system menu</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import AppKit
import Core

/// The menu bar popover: a small front panel for the deck, in place of a system menu.
///
/// Same idea as Cyclone Control's popover — a dot-matrix readout on top, every choice visible
/// as a key, commands at the bottom — so profile and page are one click instead of a submenu.
/// Everything on it is live state; nothing is decoration.
struct MenuBarPopover: View {
    @ObservedObject var controller: DockController
    @ObservedObject private var updates = UpdateChecker.shared
    let openConfigurator: () -> Void

    @AppStorage(IndustrialUI.appearanceKey) private var appearance = IndustrialUI.Appearance.dark.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            display
            keyStrip

            if let version = updates.available {
                Button("Update \(version) Available →") { NSWorkspace.shared.open(UpdateChecker.releasesURL) }
                    .buttonStyle(.industrialPrimary)
            }

            if controller.profiles.count > 1 {
                FormField("Profile") {
                    SegmentGrid(controller.profiles.map(\.id), selection: profileBinding, columns: 2) { id in
                        controller.profiles.first { $0.id == id }?.name ?? "—"
                    }
                }
            }

            if let profile = controller.activeProfile, profile.pages.count > 1 {
                FormField("Page") {
                    SegmentGrid(Array(0..<profile.pages.count), selection: pageBinding,
                                columns: min(profile.pages.count, 4)) { String(format: "%02d", $0 + 1) }
                }
            }

            FormField("Brightness") {
                DotLevelView(value: $controller.brightness) {
                    controller.setBrightness(controller.brightness)
                }
                .disabled(!controller.isConnected)
                .opacity(controller.isConnected ? 1 : 0.4)
            }

            HStack(spacing: 6) {
                Button(controller.isSleeping ? "Wake" : "Sleep") { controller.toggleSleep() }
                    .disabled(!controller.isConnected)
                Button("Redraw") { controller.renderCurrentPage() }
                    .disabled(!controller.isConnected)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }

            Button(action: openConfigurator) {
                Text("Open Configurator").frame(maxWidth: .infinity)
            }
            .buttonStyle(.industrialPrimary)
            .keyboardShortcut(",", modifiers: .command)
        }
        .padding(16)
        .frame(width: 320)
        .background(IndustrialUI.win)
        .industrialPanelDefaults()
        .id(appearance)
        .preferredColorScheme(IndustrialUI.colorScheme)
    }

    // MARK: - Display

    /// Dot-matrix readout: page number large, profile and device state beside it.
    private var display: some View {
        let profile = controller.activeProfile
        let page = (profile?.currentPageIndex ?? 0) + 1
        let pages = profile?.pages.count ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%02d", page))
                    .font(AppFonts.dot(46, weight: .black))
                    .foregroundColor(IndustrialUI.screenInk)
                Text(String(format: "/%02d", pages))
                    .font(AppFonts.dot(18, weight: .black))
                    .foregroundColor(IndustrialUI.screenDim)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text((profile?.name ?? "No profile").uppercased())
                        .font(AppFonts.label(10, weight: .bold))
                        .foregroundColor(profile?.appBundleIdentifier != nil ? IndustrialUI.screenAccent : IndustrialUI.screenInk)
                        .lineLimit(1)
                    MicroText(profile?.appBundleIdentifier != nil ? "Auto profile" : "Page", color: IndustrialUI.screenDim)
                }
            }
            HStack {
                StatusFlagsView(flags: [
                    StatusFlag("HID", on: controller.isConnected),
                    StatusFlag("AWAKE", on: controller.isConnected && !controller.isSleeping),
                    StatusFlag("AX", on: controller.isAccessibilityGranted),
                ], onScreen: true)
                Spacer()
                MicroText(deviceLine, color: IndustrialUI.screenDim)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.screen))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(IndustrialUI.screenFaint, lineWidth: 1))
    }

    private var deviceLine: String {
        guard controller.isConnected, let model = controller.detectedModel else { return "No device" }
        let name = model.description.replacingOccurrences(of: "AJAZZ ", with: "")
        return controller.firmwareVersion.map { "\(name) · FW \($0)" } ?? name
    }

    /// The six keys as they look on the deck right now, rendered once when the popover opens.
    private var keyStrip: some View {
        HStack(spacing: 6) {
            ForEach(0..<6, id: \.self) { index in
                KeyPreviewImage(controller: controller, index: index, side: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(IndustrialUI.line, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Bindings

    private var profileBinding: Binding<UUID> {
        Binding(
            get: { controller.activeProfile?.id ?? UUID() },
            set: { id in
                if let index = controller.profiles.firstIndex(where: { $0.id == id }) {
                    controller.switchProfile(to: index)
                }
            }
        )
    }

    private var pageBinding: Binding<Int> {
        Binding(
            get: { controller.activeProfile?.currentPageIndex ?? 0 },
            set: { controller.switchPage(to: $0) }
        )
    }
}
