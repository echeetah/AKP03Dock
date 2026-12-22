// <module id="Core.DockController.Lifecycle" version="1.0.0" domain="DOM-LIFECYCLE" layer="LAY-ENGINE">
//   <purpose>Idle sleep, sleep/wake of the deck, brightness, shutdown on quit, boot logo.</purpose>
//   <context>A wake runs only for a sleeping deck and never twice at once. Split out of DockController.swift (an extension; stored state stays in the class).</context>
//   <map>
//     <symbol name="DockController.refreshIdleTimer">Starts (or restarts) the idle watchdog to match the current setting</symbol>
//     <symbol name="DockController.setBrightness">public func setBrightness(_ value: Double) {</symbol>
//     <symbol name="DockController.toggleSleep">public func toggleSleep() {</symbol>
//     <symbol name="DockController.wakeAndRefresh">public func wakeAndRefresh() {</symbol>
//     <symbol name="DockController.setBootLogo">Load an image file, encode it for the device's boot logo (240x320, rotated), and</symbol>
//   </map>
//   <changes>[v1.0.0 — split from DockController 2026-12-15]</changes>
// </module>

import Foundation
import AppKit
import HID
import Combine

extension DockController {

    // MARK: - Idle Auto-Sleep


    /// How often to check for idleness. Coarse on purpose: the threshold is in minutes, so
    /// checking every 30 seconds is plenty and costs nothing.
    static let idleCheckInterval: TimeInterval = 30

    /// Starts (or restarts) the idle watchdog to match the current setting.
    ///
    /// Distinct from the system-sleep handling in `StatusMonitor`: this is the deck going dark
    /// because *the deck* hasn't been touched, while the Mac may be in active use.
    public func refreshIdleTimer() {
        idleTimer?.invalidate()
        idleTimer = nil

        guard SettingsStore.shared.idleSleepMinutes > 0 else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.idleCheckInterval, repeats: true) { [weak self] _ in
            self?.checkIdle()
        }
        // `.common` so the timer keeps firing while a menu or a window resize has the main
        // run loop in a tracking mode.
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    func checkIdle() {
        let minutes = SettingsStore.shared.idleSleepMinutes
        guard minutes > 0, isConnected, !isSleeping else { return }
        guard Date().timeIntervalSince(lastInteraction) >= Double(minutes) * 60 else { return }
        Log.info("[DockController] Idle for \(minutes) min — sleeping the display")
        toggleSleep()
    }

    /// Records deck activity, and wakes the display if idle-sleep had turned it off.
    ///
    /// Called for every physical event, including releases and encoder detents, so that
    /// holding a key or spinning a knob counts as being in use.
    func noteInteraction() {
        lastInteraction = Date()
        if isSleeping {
            // The press that wakes the deck should not also fire the key's action — you press
            // to wake, then press to act, which is how every backlit keyboard behaves.
            wakeAndRefresh()
        }
    }

    // MARK: - Device Control

    public func setBrightness(_ value: Double) {
        self.brightness = value
        SettingsStore.shared.brightness = value
        let connected = isConnected
        renderQueue.async { [weak self] in
            guard let self = self, connected else { return }
            do {
                try self.driver.setBrightness(Self.clampBrightness(value))
            } catch {
                self.reportError(error, context: "Failed to set brightness")
            }
        }
    }

    public func toggleSleep() {
        if isSleeping {
            wakeAndRefresh()
        } else {
            let connected = isConnected
            renderQueue.async { [weak self] in
                guard let self = self, connected else { return }
                self.widgetEngine.stopAll()
                self.gifAnimator.stopAll()
                do {
                    try self.driver.sleep()
                } catch {
                    self.reportError(error, context: "Failed to put device to sleep")
                }
                DispatchQueue.main.async { self.setSleeping(true) }
            }
        }
    }

    public func wakeAndRefresh() {
        // A wake already in flight covers this one (two notifications, or a key press during
        // the system wake).
        guard isConnected, !wakeInFlight else { return }
        wakeInFlight = true
        let brightness = self.brightness
        let page = self.activePage
        let rotate = self.detectedModel?.requiresImageRotation ?? false
        let imageSize = self.imageSize
        let plans = page.map { renderPlans(for: $0) } ?? [:]
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.reinitializeDeviceAndRender(brightness: brightness, page: page, plans: plans,
                                             rotate: rotate, imageSize: imageSize)
            DispatchQueue.main.async {
                self.setSleeping(false)
                self.wakeInFlight = false
            }
        }
    }


    // MARK: - Boot Logo

    /// Load an image file, encode it for the device's boot logo (240x320, rotated), and
    /// upload it. Errors (unreadable file, encoding failure, HID failure) are surfaced via
    /// `lastError`.
    public func setBootLogo(fileURL: URL) {
        let connected = isConnected
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            guard connected else {
                self.reportError(HIDError.notConnected, context: "Failed to set boot logo")
                return
            }
            guard let nsImage = NSImage(contentsOf: fileURL),
                  let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                self.reportError(HIDError.invalidResponse, context: "Failed to read boot logo image")
                return
            }
            do {
                let jpegData = try ImageEncoder.encodeBootLogo(image: cgImage)
                try self.driver.setBootLogo(jpegData: jpegData)
            } catch {
                self.reportError(error, context: "Failed to set boot logo")
            }
        }
    }
}
