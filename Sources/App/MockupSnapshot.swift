// <module id="App.MockupSnapshot" version="1.2.0" domain="DOM-TOOLING" layer="LAY-UI">
//   <purpose>Diagnostics: render the mockup, the window or a sheet to PNG without a device (--render-mockup, --render-window).</purpose>
//   <map>
//     <symbol name="MockupSnapshot">Renders the hardware mockup to a PNG, with no window and no device</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — sheets render at their fitting height] [v1.2.0 — --profile/--page for the window]</changes>
// </module>

import SwiftUI
import AppKit
import Core

/// Renders the hardware mockup to a PNG, with no window and no device.
///
/// The mockup is the one part of this app that can only be judged by looking at it, and
/// checking it otherwise means launching the app, opening the configurator and taking a
/// screenshot by hand. `SwiftUI.ImageRenderer` draws the real view offscreen instead, so a
/// change to the layout constants can be verified in one command:
///
/// ```bash
/// AKP03DockApp --render-mockup /tmp/mockup.png
/// ```
///
/// It renders the genuine `DeckFaceView`, not a copy, so it cannot drift from what the app
/// actually shows.
enum MockupSnapshot {

    /// The argument following `flag`, if any.
    private static func value(after flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
              CommandLine.arguments.indices.contains(index + 1) else { return nil }
        let next = CommandLine.arguments[index + 1]
        return next.hasPrefix("--") ? nil : next
    }

    /// Handles `--render-mockup <path>` if present. Returns true if it did, in which case the
    /// process should exit rather than starting the app.
    @MainActor
    static func handleCommandLineIfRequested() -> Bool {
        if let path = value(after: "--render-window") {
            renderWindow(to: path)
            return true
        }
        guard let flagIndex = CommandLine.arguments.firstIndex(of: "--render-mockup") else {
            return false
        }
        let path = CommandLine.arguments.indices.contains(flagIndex + 1)
            ? CommandLine.arguments[flagIndex + 1]
            : "mockup.png"

        // A controller that never opens the device, but does load the real profiles — an empty
        // mockup would show six blank keys and prove nothing about the previews.
        let controller = DockController()
        try? controller.profileManager.loadProfiles()
        controller.profiles = controller.profileManager.profiles

        // `--profile <name>` and `--page <n>` pick what to draw. Without them the first profile
        // is used. Useful for checking a preset that isn't the active one without switching the
        // running app over to it.
        let named = value(after: "--profile").map { name in
            controller.profiles.first { $0.name.localizedCaseInsensitiveContains(name) }
        } ?? controller.profileManager.activeProfile
        let profile = named ?? controller.profileManager.activeProfile
        let pageIndex = value(after: "--page").flatMap(Int.init).map { $0 - 1 } ?? 0

        controller.activeProfile = profile
        controller.activePage = profile?.pages.indices.contains(pageIndex) == true
            ? profile?.pages[pageIndex]
            : profile?.pages.first
        print("   profile: \(profile?.name ?? "none")  page: \(controller.activePage?.name ?? "none")")
        let view = DeckFaceView(controller: controller,
                                selection: .constant(.button(0)),
                                scale: 3.7)
            .padding(40)
            .background(Color(white: 0.15))

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2  // retina, so hairlines and gradients are judged fairly

        guard let cgImage = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cgImage)
                  .representation(using: .png, properties: [:]) else {
            print("❌ Could not render the mockup")
            return true
        }

        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("✅ Wrote the hardware mockup to \(path)")
        } catch {
            print("❌ Could not write \(path): \(error)")
        }
        return true
    }

    /// `--render-window <path>`: the whole configurator window, drawn by AppKit offscreen.
    ///
    /// `ImageRenderer` cannot draw AppKit-backed controls (menus, text fields, split views),
    /// so the window is hosted in a real, never-shown `NSWindow` and captured with
    /// `cacheDisplay`, which is what the screen would show.
    @MainActor
    private static func renderWindow(to path: String) {
        let controller = DockController()
        try? controller.profileManager.loadProfiles()
        controller.profiles = controller.profileManager.profiles
        let named = value(after: "--profile").flatMap { name in
            controller.profiles.first { $0.name.localizedCaseInsensitiveContains(name) }
        }
        controller.activeProfile = named ?? controller.profileManager.activeProfile
        let pageIndex = value(after: "--page").flatMap(Int.init).map { $0 - 1 } ?? 0
        if var p = controller.activeProfile, p.pages.indices.contains(pageIndex) {
            p.currentPageIndex = pageIndex
            controller.activeProfile = p
        }
        controller.activePage = controller.activeProfile.flatMap { $0.pages.indices.contains(pageIndex) ? $0.pages[pageIndex] : $0.pages.first }

        // `--sheet obs|symbols|setup|key|knob` (`--key N` picks the key or knob) draws one of the sheets instead of the main window.
        let root: AnyView
        var size = NSSize(width: 1100, height: 720)
        switch value(after: "--sheet") {
        case "obs": root = AnyView(OBSConfigView(obsClient: controller.obsClient)); size = NSSize(width: 400, height: 260)
        case "setup": root = AnyView(SetupView(controller: controller)); size = NSSize(width: 420, height: 440)
        case "menubar": root = AnyView(MenuBarPopover(controller: controller) {}); size = NSSize(width: 320, height: 520)
        case "key": root = AnyView(ButtonInspectorView(controller: controller, buttonIndex: value(after: "--key").flatMap(Int.init).map { $0 - 1 } ?? 0)); size = NSSize(width: 380, height: 2200)
        case "knob": root = AnyView(EncoderInspectorView(controller: controller, encoderIndex: value(after: "--key").flatMap(Int.init).map { $0 - 1 } ?? 0)); size = NSSize(width: 380, height: 1600)
        case "symbols": root = AnyView(SymbolBrowserView { _ in }); size = NSSize(width: 440, height: 520)
        default: root = AnyView(SettingsView(controller: controller))
        }
        if let h = value(after: "--height").flatMap(Double.init) { size.height = h }
        let host = NSHostingView(rootView: root)
        // Sheets take their own height: a fixed guess left white bands above and below.
        if let sheet = value(after: "--sheet"), !["key", "knob"].contains(sheet) {
            let fit = host.fittingSize
            if fit.height > 0 { size.height = fit.height }
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: IndustrialUI.isLight ? .aqua : .darkAqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI settle its first layout pass and async image loads.
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("❌ Could not render the window"); return
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            print("✅ Wrote the configurator window to \(path)")
        } catch {
            print("❌ Could not write \(path): \(error)")
        }
    }
}
