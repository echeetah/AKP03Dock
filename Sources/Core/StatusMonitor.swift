// <module id="Core.StatusMonitor" version="1.0.0" domain="DOM-LIFECYCLE" layer="LAY-IO">
//   <purpose>Watches the frontmost app, app launches/quits, system and display sleep/wake, and Accessibility permission.</purpose>
//   <context>Display sleep and wake are treated like system sleep and wake.</context>
//   <map>
//     <symbol name="StatusMonitor">Observes macOS system state, active applications, and power events</symbol>
//     <symbol name="StatusMonitor.start">Start monitoring system events</symbol>
//     <symbol name="StatusMonitor.stop">Stop all active observers</symbol>
//     <symbol name="StatusMonitor.requestAccessibilityPermissions">Prompt macOS to request Accessibility permissions for the app</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import AppKit

/// Observes macOS system state, active applications, and power events.
public class StatusMonitor {
    
    public var onActiveAppChanged: ((String) -> Void)?
    /// Called on the main thread when any application launches or quits. Distinct from
    /// `onActiveAppChanged`: quitting an app does not necessarily change which one is
    /// frontmost in a way that arrives as an activation, so anything reflecting "is this app
    /// running" needs this instead.
    public var onRunningAppsChanged: (() -> Void)?
    public var onSystemWillSleep: (() -> Void)?
    public var onSystemDidWake: (() -> Void)?
    /// Called with the current Accessibility-trust state whenever it is re-checked (app
    /// becomes active, or on the low-frequency fallback timer). Always called on the main
    /// thread/queue.
    public var onAccessibilityChanged: ((Bool) -> Void)?

    private var observers: [NSObjectProtocol] = []
    /// Registered on `NotificationCenter.default` (not `NSWorkspace`'s center), so it is
    /// tracked and torn down separately from `observers`.
    private var activeAppObserver: NSObjectProtocol?
    private var accessibilityCheckTimer: Timer?

    public init() {}

    deinit {
        stop()
    }

    /// Start monitoring system events.
    public func start() {
        stop()

        let wsCenter = NSWorkspace.shared.notificationCenter
        
        // 1. Frontmost App Activation
        let appObserver = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            self?.onActiveAppChanged?(bundleID)
        }
        observers.append(appObserver)
        
        // 2. Applications launching and quitting
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.onRunningAppsChanged?()
            })
        }

        // 3. System Sleep
        let sleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemWillSleep?()
        }
        observers.append(sleepObserver)
        
        // 3. System Wake
        let wakeObserver = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemDidWake?()
        }
        observers.append(wakeObserver)
        
        // 4. Screens Sleep
        let screensSleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemWillSleep?()
        }
        observers.append(screensSleepObserver)
        
        // 5. Screens Wake
        let screensWakeObserver = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onSystemDidWake?()
        }
        observers.append(screensWakeObserver)

        // 6. Re-check Accessibility permission when the app regains focus, so a banner shown
        // because access was missing clears automatically once the user grants it in System
        // Settings without needing to restart the app.
        activeAppObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onAccessibilityChanged?(Self.isAccessibilityTrusted)
        }

        // 7. Low-frequency fallback timer, in case the user grants access without switching
        // focus back to this app (e.g. via a shortcut or another window).
        let timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.onAccessibilityChanged?(Self.isAccessibilityTrusted)
        }
        accessibilityCheckTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Stop all active observers.
    public func stop() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()

        if let activeAppObserver = activeAppObserver {
            NotificationCenter.default.removeObserver(activeAppObserver)
            self.activeAppObserver = nil
        }

        accessibilityCheckTimer?.invalidate()
        accessibilityCheckTimer = nil
    }
    
    /// Check if the process has Accessibility permissions to post CGEvents.
    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }
    
    /// Prompt macOS to request Accessibility permissions for the app.
    public static func requestAccessibilityPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }
}
