// <module id="App.AKP03DockApp" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>App entry: menu bar extra, configurator window, launch-time setup (fonts, Dock icon, controller start).</purpose>
//   <context>The controller starts at launch so the deck works without the configurator ever being opened.</context>
//   <map>
//     <symbol name="AppDelegate">Starts the dock as soon as the process launches, rather than waiting for a window</symbol>
//     <symbol name="AKP03DockApp">struct AKP03DockApp: App {</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core
import AppKit

/// Starts the dock as soon as the process launches, rather than waiting for a window.
///
/// This app normally runs headless in the menu bar — at login it launches with no window
/// open at all. Starting the controller from the configurator window's `onAppear` (as this
/// used to) meant the HID driver never came up until the user manually opened the
/// configurator, so the device sat blank after every reboot.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppFonts.register()
        // Set the Dock tile from the bundle's own icon file. macOS caches app icons by path and
        // kept showing a previous icon after it changed, even across Dock restarts; an
        // explicitly set image is what the running app's tile shows regardless of that cache.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        // Diagnostic: render the hardware mockup and quit without touching the device or the
        // user's profiles. Handled here rather than in `main` because SwiftUI's `App` owns the
        // entry point.
        if MockupSnapshot.handleCommandLineIfRequested() {
            NSApp.terminate(nil)
            return
        }
        DockController.shared.start()
    }

    /// Clear and sleep the panel on quit, so the deck isn't left showing a page owned by a
    /// process that no longer exists.
    func applicationWillTerminate(_ notification: Notification) {
        DockController.shared.shutdownDevice()
    }
}

@main
struct AKP03DockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = DockController.shared
    @Environment(\.openWindow) private var openWindow


    var body: some Scene {
        // MARK: - Menu Bar Extra
        MenuBarExtra {
            MenuBarPopover(controller: controller) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "configurator")
            }
        } label: {
            Image(nsImage: MenuBarIcon.image)
        }
        // A panel rather than a system menu, so it can be drawn in the app's own style.
        .menuBarExtraStyle(.window)
        
        // MARK: - Configurator Window
        // No `onAppear { start() }` here — the app delegate starts the controller at launch
        // so the device is live without the configurator ever being opened.
        Window("AKP03 Dock Configurator", id: "configurator") {
            SettingsView(controller: controller)
        }
        .windowResizability(.contentSize)
    }
}
