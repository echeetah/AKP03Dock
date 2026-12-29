// <module id="App.ProfileTabsView" version="1.2.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Profile tabs above the mockup with the add and profile-action panels.</purpose>
//   <map>
//     <symbol name="ProfileTabsView">Profiles as tabs sitting directly on top of the device mockup</symbol>
//   </map>
//   <invariant id="INV-R2-D03-9215659" checks="REQ-R2-D03" accepts="EXP-R2-D03" proof="profile.edit-rolled-back" logs="evidence" />
//   <changes>[v1.2.0 — R2-D03] [v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — version history in the profile panel]</changes>
// </module>

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Core

/// Profiles as tabs sitting directly on top of the device mockup.
///
/// The placement mirrors the hierarchy: a profile owns pages, pages own the keys, so the tabs
/// sit above the device and the page strip below it. It replaced a separate left-hand column,
/// which spent a third of the window's width on a list of two names and broke the two-panel
/// layout of the design probe. All tabs are always visible — a profile switcher hidden in a
/// menu was the alternative, and hidden controls are what the design notes rule out.
///
/// Everything the old column could do is still here:
/// - click a tab to switch;
/// - `+` to create or import;
/// - `⋯` on the active tab to export it, tie it to an app, untie it, or delete it.
///
/// Both open panels in the app's own style rather than system menus, which could not be drawn
/// to match and hid the profile actions behind a right-click nobody would guess.
struct ProfileTabsView: View {
    @ObservedObject var controller: DockController

    @State private var showingNewProfileSheet = false
    @State private var newProfileName = ""
    @State private var newProfileApp = ""
    @State private var showingAddPanel = false
    @State private var actionsForProfile: UUID?
    @State private var confirmingDelete = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(controller.profiles.enumerated()), id: \.element.id) { index, profile in
                tab(for: profile, at: index)
            }

            Button { showingAddPanel = true } label: {
                Text("+")
                    .font(AppFonts.label(12, weight: .bold))
                    .foregroundColor(IndustrialUI.dim)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New or imported profile")
            .popover(isPresented: $showingAddPanel, arrowEdge: .bottom) {
                PanelPopover(micro: "Profiles · \(controller.profiles.count)", title: "Add") {
                    Button("New Profile…") {
                        showingAddPanel = false
                        newProfileName = ""
                        newProfileApp = ""
                        showingNewProfileSheet = true
                    }
                    .buttonStyle(.industrialPrimary)
                    Button("Import Profile…") {
                        showingAddPanel = false
                        importProfile()
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .sheet(isPresented: $showingNewProfileSheet) { newProfileSheet }
    }

    // MARK: Tab

    private func tab(for profile: Profile, at index: Int) -> some View {
        let active = index == controller.activeProfileIndex
        return HStack(spacing: 0) {
            tabButton(for: profile, at: index, active: active)
            if active {
                // Always visible on the active tab: the actions are discoverable by looking.
                Button {
                    confirmingDelete = false
                    actionsForProfile = profile.id
                } label: {
                    Text("⋯")
                        .font(AppFonts.label(13, weight: .bold))
                        .foregroundColor(IndustrialUI.dim)
                        .frame(width: 26, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Profile actions")
                .popover(isPresented: Binding(
                    get: { actionsForProfile == profile.id },
                    set: { if !$0 { actionsForProfile = nil } }
                ), arrowEdge: .bottom) {
                    actionsPanel(for: profile, at: index)
                }
            }
        }
        .background(active ? IndustrialUI.panel : Color.clear)
        .overlay(alignment: .top) {
            // The active tab carries the accent along its top edge, the way a selected key
            // carries it around its outline.
            if active { Rectangle().fill(IndustrialUI.orange).frame(height: 2) }
        }
        .overlay(Rectangle().strokeBorder(active ? IndustrialUI.line : Color.clear, lineWidth: 1))
    }

    private func tabButton(for profile: Profile, at index: Int, active: Bool) -> some View {
        Button {
            controller.switchProfile(to: index)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name.uppercased())
                    .font(AppFonts.label(10, weight: .bold))
                    .tracking(0.8)
                    .foregroundColor(active ? IndustrialUI.ink : IndustrialUI.dim)
                    .lineLimit(1)

                // The app this profile follows, when it has one: the reason a tab may become
                // active on its own, shown where you'd look for it.
                if let app = profile.appBundleIdentifier {
                    Text("AUTO · \(Self.displayName(forBundleIdentifier: app).uppercased())")
                        .font(AppFonts.label(8, weight: .medium))
                        .foregroundColor(active ? IndustrialUI.orange : IndustrialUI.dim)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, active ? 2 : 12)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func actionsPanel(for profile: Profile, at index: Int) -> some View {
        PanelPopover(micro: "Profile \(String(format: "%02d", index + 1)) · \(profile.pages.count) pages",
                     title: profile.name) {
            Button("Export…") {
                actionsForProfile = nil
                export(at: index, name: profile.name)
            }
            FormField(profile.appBundleIdentifier.map { "Auto · \(Self.displayName(forBundleIdentifier: $0))" }
                      ?? "Auto-Switch") {
                HStack(spacing: 6) {
                    Button(profile.appBundleIdentifier == nil ? "Choose App…" : "Change App…") {
                        actionsForProfile = nil
                        chooseAutoSwitchApp(forProfileAt: index)
                    }
                    if profile.appBundleIdentifier != nil {
                        Button("Stop") { controller.setAutoSwitchApp(nil, forProfileAt: index) }
                    }
                }
            }
            if index == controller.activeProfileIndex {
                let versions = controller.versions()
                FormField("Versions · \(versions.count)") {
                    if versions.isEmpty {
                        FormNote("Saved automatically, at most one a minute while you edit.")
                    } else {
                        VStack(spacing: 4) {
                            ForEach(versions.prefix(6), id: \.url) { v in
                                Button(Self.versionLabel(v.date)) {
                                    actionsForProfile = nil
                                    controller.restoreVersion(v.url)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            if controller.profiles.count > 1 {
                // Two steps, in place: deleting a profile cannot be undone, and a dialog would
                // be one more system window in the wrong style.
                Button(confirmingDelete ? "Confirm Delete" : "Delete Profile") {
                    if confirmingDelete {
                        actionsForProfile = nil
                        confirmingDelete = false
                        controller.deleteProfile(at: index)
                    } else {
                        confirmingDelete = true
                    }
                }
                .buttonStyle(.industrialDestructive)
            }
        }
    }

    /// "TODAY 18:42", "YESTERDAY 09:10" or "12 DEC 18:42" for a version; "SAVED COPY" for a
    /// backup whose name carries no time (one made by hand).
    static func versionLabel(_ date: Date?) -> String {
        guard let date = date else { return "Saved copy" }
        let time = DateFormatter(); time.dateFormat = "HH:mm"
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today \(time.string(from: date))" }
        if cal.isDateInYesterday(date) { return "Yesterday \(time.string(from: date))" }
        let day = DateFormatter(); day.dateFormat = "d MMM HH:mm"
        return day.string(from: date)
    }

    // MARK: Sheet

    private var newProfileSheet: some View {
        SheetChrome(micro: "Profile · \(controller.profiles.count + 1)", title: "New Profile") {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                FormField("Name") {
                    TextField("Editing", text: $newProfileName)
                }
                FormField("Auto-Switch App · Bundle ID") {
                    TextField("Optional, e.g. com.apple.Safari", text: $newProfileApp)
                }
                HStack {
                    Button("Cancel") { showingNewProfileSheet = false }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Create") {
                        let name = newProfileName.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        let app = newProfileApp.isEmpty ? nil : newProfileApp
                        guard controller.createProfile(name: name, appBundleID: app) else { return }
                        showingNewProfileSheet = false
                    }
                    .buttonStyle(.industrialPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
        }
        .frame(width: 360)
    }

    // MARK: Panels

    private func export(at index: Int, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        // Named after the profile, since "profile.json" tells you nothing once a few of them
        // are sitting in a folder together.
        panel.nameFieldStringValue = "\(name).json"
        if panel.runModal() == .OK, let url = panel.url {
            controller.exportProfile(at: index, to: url)
        }
    }

    private func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // A shared profile can run code on a key press. List what it would run and ask first.
        if let risks = try? controller.risksOfProfile(at: url), !risks.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "This profile runs commands"
            let lines = risks.prefix(12).map { "• \($0.location) — \($0.kind.rawValue): \($0.detail.prefix(120))" }
            let more = risks.count > 12 ? "\n…and \(risks.count - 12) more" : ""
            alert.informativeText = "Its keys can run these as you, with your permissions:\n\n"
                + lines.joined(separator: "\n") + more
                + "\n\nImport it only if you trust where it came from."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Import Anyway")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        controller.importProfile(from: url)
    }

    private func chooseAutoSwitchApp(forProfileAt index: Int) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let bundleID = Bundle(url: url)?.bundleIdentifier {
            controller.setAutoSwitchApp(bundleID, forProfileAt: index)
        }
    }

    /// An app's name as Finder shows it, falling back to the bundle identifier.
    static func displayName(forBundleIdentifier bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }
}
