// <module id="Core.ActionExecutor" version="1.0.0" domain="DOM-ACTIONS" layer="LAY-IO">
//   <purpose>Performs actions: synthetic keystrokes and mouse events, launching apps, URLs, media keys, shell commands, Shortcuts, OBS calls.</purpose>
//   <context>Keystrokes need Accessibility permission; without it CGEvents are dropped silently by macOS.</context>
//   <map>
//     <symbol name="ActionExecutor">Executes actions triggered by AKP03 button presses and encoder events</symbol>
//     <symbol name="ActionExecutor.execute">Execute a given action</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import HID
import AppKit
import Carbon.HIToolbox

/// Executes actions triggered by AKP03 button presses and encoder events.
public class ActionExecutor {
    
    public var onSwitchProfile: ((UUID) -> Void)?
    public var onSwitchPage: ((Int) -> Void)?
    /// Enter a folder page, remembering the page we came from.
    public var onOpenFolder: ((Int) -> Void)?
    /// Return to whichever page opened the current folder.
    public var onFolderBack: (() -> Void)?
    public var obsClient: OBSClient?
    /// A command or Shortcut that failed: exit status non-zero, or it could not start.
    /// Called on the main thread with a short message for the user.
    public var onActionFailed: ((String) -> Void)?

    /// Multi-actions run one after another, never interleaved: a second press of the key
    /// waits for the first sequence to finish instead of typing over it.
    private let sequenceQueue = DispatchQueue(label: "com.akp03dock.multiaction", qos: .userInitiated)
    
    public init(obsClient: OBSClient? = nil) {
        self.obsClient = obsClient
    }
    
    /// Execute a given action.
    /// - Parameter action: The `Action` to perform.
    public func execute(_ action: Action) {
        switch action {
        case .hotkey(let hotkey):
            executeHotkey(hotkey)
            
        case .mouse(let mouseAction):
            executeMouseAction(mouseAction)

        case .launchApp(let bundleIdentifier):
            launchApp(bundleIdentifier: bundleIdentifier)
            
        case .openURL(let urlString):
            openURL(urlString: urlString)
            
        case .mediaControl(let mediaAction):
            executeMediaAction(mediaAction)
            
        case .shellCommand(let command):
            executeShellCommand(command)
            
        case .runShortcut(let name):
            runShortcut(named: name)

        case .typeText(let text):
            typeText(text)

        case .obs(let obsAction):
            obsClient?.executeAction(obsAction)
            
        case .widget(let widgetType):
            executeWidgetAction(widgetType)
            
        case .switchProfile(let profileID):
            DispatchQueue.main.async { [weak self] in
                self?.onSwitchProfile?(profileID)
            }
            
        case .switchPage(let pageIndex):
            DispatchQueue.main.async { [weak self] in
                self?.onSwitchPage?(pageIndex)
            }
            
        case .openFolder(let pageIndex):
            DispatchQueue.main.async { [weak self] in
                self?.onOpenFolder?(pageIndex)
            }

        case .folderBack:
            DispatchQueue.main.async { [weak self] in
                self?.onFolderBack?()
            }

        case .microphoneMute:
            InputDevices.toggleMicrophone()

        case .multiAction(let actions, let delayMs):
            executeMultiAction(actions: actions, delayMs: delayMs)
            
        case .none:
            break
        }
    }
    
    // MARK: - Action Handlers
    
    private func executeHotkey(_ hotkey: HotkeyAction) {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(hotkey.keyCode)
        
        var flags: CGEventFlags = []
        if hotkey.command { flags.insert(.maskCommand) }
        if hotkey.shift { flags.insert(.maskShift) }
        if hotkey.option { flags.insert(.maskAlternate) }
        if hotkey.control { flags.insert(.maskControl) }
        
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        
        keyDown.flags = flags
        keyUp.flags = flags
        
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
    
    /// Posts a synthetic scroll or click to the HID event tap.
    ///
    /// Uses `.hidSystemState` as the event source so the events enter the system at the same
    /// point hardware ones do — apps cannot tell them apart, and the user's "Natural
    /// scrolling" preference is applied downstream by macOS rather than by us.
    ///
    /// Requires Accessibility permission; without it macOS silently drops these (see
    /// `DockController.warnIfInputActionBlocked`, which surfaces that to the user).
    private func executeMouseAction(_ mouseAction: MouseAction) {
        let source = CGEventSource(stateID: .hidSystemState)

        switch mouseAction {
        case .scroll(let direction, let amount):
            // Clamped because this value is user-typed and ends up in an Int32 field.
            let steps = Int32(max(1, min(100, amount)))

            // CoreGraphics sign convention: positive wheel1 scrolls up, positive wheel2
            // scrolls left. `.line` units mean "wheel notches" rather than pixels, which is
            // what a real scroll wheel reports and what makes one encoder detent feel like
            // one notch.
            let vertical: Int32
            let horizontal: Int32
            switch direction {
            case .up:    (vertical, horizontal) = (steps, 0)
            case .down:  (vertical, horizontal) = (-steps, 0)
            case .left:  (vertical, horizontal) = (0, steps)
            case .right: (vertical, horizontal) = (0, -steps)
            }

            guard let event = CGEvent(
                scrollWheelEvent2Source: source,
                units: .line,
                wheelCount: 2,
                wheel1: vertical,
                wheel2: horizontal,
                wheel3: 0
            ) else { return }
            event.post(tap: .cghidEventTap)

        case .click(let button, let clickCount):
            // Click where the pointer already is. Deliberately never moves the cursor — a
            // deck press shouldn't teleport the pointer away from what the user is doing.
            let location = CGEvent(source: nil)?.location ?? .zero

            let downType: CGEventType
            let upType: CGEventType
            let cgButton: CGMouseButton
            switch button {
            case .left:
                (downType, upType, cgButton) = (.leftMouseDown, .leftMouseUp, .left)
            case .right:
                (downType, upType, cgButton) = (.rightMouseDown, .rightMouseUp, .right)
            case .middle:
                (downType, upType, cgButton) = (.otherMouseDown, .otherMouseUp, .center)
            }

            let clicks = max(1, min(3, clickCount))
            for click in 1...clicks {
                guard let down = CGEvent(mouseEventSource: source, mouseType: downType,
                                         mouseCursorPosition: location, mouseButton: cgButton),
                      let up = CGEvent(mouseEventSource: source, mouseType: upType,
                                       mouseCursorPosition: location, mouseButton: cgButton) else { return }

                // A double-click is ONE click stream with an incrementing click-state field,
                // not two independent clicks. Without this, apps see two single clicks and
                // never trigger double-click behaviour (open, select word, etc.).
                down.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                up.setIntegerValueField(.mouseEventClickState, value: Int64(click))

                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func launchApp(bundleIdentifier: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
        }
    }
    
    private func openURL(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
    
    private func executeMediaAction(_ mediaAction: MediaAction) {
        let keyType: Int32
        switch mediaAction {
        case .playPause:
            keyType = Int32(NX_KEYTYPE_PLAY)
        case .next:
            keyType = Int32(NX_KEYTYPE_NEXT)
        case .previous:
            keyType = Int32(NX_KEYTYPE_PREVIOUS)
        case .volumeUp:
            keyType = Int32(NX_KEYTYPE_SOUND_UP)
        case .volumeDown:
            keyType = Int32(NX_KEYTYPE_SOUND_DOWN)
        case .mute:
            keyType = Int32(NX_KEYTYPE_MUTE)
        case .brightnessUp:
            keyType = Int32(NX_KEYTYPE_BRIGHTNESS_UP)
        case .brightnessDown:
            keyType = Int32(NX_KEYTYPE_BRIGHTNESS_DOWN)
        }
        
        func postAuxKey(key: Int32, down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | (down ? 0xa00 : 0xb00))
            if let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) {
                event.cgEvent?.post(tap: .cghidEventTap)
            }
        }
        
        postAuxKey(key: keyType, down: true)
        postAuxKey(key: keyType, down: false)
    }
    
    private func executeWidgetAction(_ widgetType: WidgetType) {
        switch widgetType {
        case .microphone:
            // The mic widget's own press is the obvious thing: mute or unmute.
            InputDevices.toggleMicrophone()
        case .camera:
            // Nothing can switch another app's camera; the key only reports it.
            break
        case .cpu, .ram, .disk:
            // Launch Activity Monitor
            launchApp(bundleIdentifier: "com.apple.ActivityMonitor")
        case .clock:
            // Open Clock app or Calendar
            launchApp(bundleIdentifier: "com.apple.clock")
        case .nowPlaying:
            // Bring forward whichever player is actually playing, rather than assuming one.
            let source = NowPlayingProvider.shared.snapshot?.source
            launchApp(bundleIdentifier: source == "Spotify" ? "com.spotify.client" : "com.apple.Music")
        case .network, .battery:
            // These used to launch "com.apple.Preference.Network" / "com.apple.Preferences_Battery",
            // which are System Settings *pane* identifiers, not app bundle identifiers —
            // `urlForApplication` returned nil and the button did nothing at all. Open the
            // relevant pane through its x-apple.systempreferences URL scheme instead.
            let pane = (widgetType == .network)
                ? "x-apple.systempreferences:com.apple.Network-Settings.extension"
                : "x-apple.systempreferences:com.apple.Battery-Settings.extension"
            openURL(urlString: pane)
        }
    }
    
    /// Runs a Shortcuts.app shortcut by name via the `shortcuts` CLI.
    ///
    /// Uses the CLI rather than the `shortcuts://run-shortcut?name=` URL scheme because the
    /// URL scheme brings Shortcuts.app to the front every time, which is the wrong behaviour
    /// for a deck key: you press it to do something, not to look at an app.
    ///
    /// Fire-and-forget, like shell commands — a shortcut may run for a long time and the dock
    /// has nowhere to display its output.
    private func runShortcut(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            // Passed as a separate argument, not interpolated into a shell string, so a
            // shortcut name containing spaces or quotes can't be misparsed.
            process.arguments = ["run", trimmed]
            process.standardError = Pipe()
            process.terminationHandler = { [weak self] p in
                guard p.terminationStatus != 0 else { return }
                self?.reportFailure("Shortcut \"\(trimmed)\" failed (exit \(p.terminationStatus)). Check its name in Shortcuts.")
            }
            do {
                try process.run()
            } catch {
                self.reportFailure("Could not run Shortcut \"\(trimmed)\": \(error.localizedDescription)")
            }
        }
    }

    /// Types `text` into the front app with Unicode keyboard events, so any character works
    /// whatever the keyboard layout. Sent in chunks: one event carries at most 20 UTF-16 units.
    /// Line breaks are sent as Return presses, which is what text fields expect.
    private func typeText(_ text: String) {
        guard !text.isEmpty else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        func press(_ units: [UniChar]) {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                e.post(tap: .cghidEventTap)
            }
        }
        func pressReturn() {
            for down in [true, false] {
                CGEvent(keyboardEventSource: source, virtualKey: 0x24, keyDown: down)?.post(tap: .cghidEventTap)
            }
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let units = Array(line.utf16)
            var start = 0
            while start < units.count {
                var end = min(start + 20, units.count)
                // Never split a surrogate pair (emoji) across two events.
                if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
                press(Array(units[start..<end]))
                start = end
            }
            if i < lines.count - 1 { pressReturn() }
        }
    }

    /// Runs `command` through `/bin/zsh -c`, detached, on a background queue.
    ///
    /// Deliberately fire-and-forget: the dock has no UI to show command output, and blocking
    /// here would stall the button that triggered it. Note the process is *not* waited on, so
    /// a long-running command keeps running after the button press completes.
    ///
    /// Security note: this executes arbitrary user-authored shell, by design — it is the
    /// "Run Command" action. Profiles are plain JSON in Application Support, so anything that
    /// can write there can run code as the user; that is inherent to the feature.
    private func executeShellCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-c", trimmed]
            // Not waited on: a long command keeps running. Its exit status still arrives here,
            // so a failing command is no longer silent.
            process.terminationHandler = { [weak self] p in
                guard p.terminationStatus != 0 else { return }
                let head = String(trimmed.prefix(40))
                self?.reportFailure("Command failed (exit \(p.terminationStatus)): \(head)")
            }
            do {
                try process.run()
            } catch {
                self.reportFailure("Command could not start: \(error.localizedDescription)")
            }
        }
    }
    
    private func reportFailure(_ message: String) {
        Log.error("[ActionExecutor] \(message)")
        DispatchQueue.main.async { [weak self] in self?.onActionFailed?(message) }
    }

    private func executeMultiAction(actions: [Action], delayMs: Int) {
        sequenceQueue.async { [weak self] in
            for action in actions {
                self?.execute(action)
                if delayMs > 0 {
                    Thread.sleep(forTimeInterval: Double(delayMs) / 1000.0)
                }
            }
        }
    }
}
