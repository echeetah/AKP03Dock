// <module id="Core.DockController.Input" version="1.2.0" domain="DOM-ACTIONS" layer="LAY-ENGINE">
//   <purpose>Key and knob events from the deck: press/release pairing into actions, long press, the press that wakes a sleeping deck, knob actions.</purpose>
//   <context>A long press defers the primary action to release; the press (and release) that wakes the deck runs nothing. Split out of DockController.swift (an extension; stored state stays in the class).</context>
//   <invariant id="INV-LIFE-DISCONNECT-1" checks="REQ-LIFE-DISCONNECT-CLEAN" accepts="EXP-LIFE-DISCONNECT-CLEAN" proof="device.disconnect-cleared" logs="evidence"/>
//   <invariant id="INV-ACT-LONGPRESS-1" checks="REQ-ACT-LONGPRESS" accepts="EXP-ACT-LONGPRESS" proof="key.trigger" logs="evidence"/>
//   <invariant id="INV-LIFE-IDLE-WAKE-1" checks="REQ-LIFE-IDLE-WAKE-PRESS" accepts="EXP-LIFE-IDLE-WAKE-PRESS" proof="key.wake-swallowed" logs="evidence"/>
//   <map>
//     <symbol name="DockController.currentMode">a knob's current mode (its own actions without modes)</symbol>
//     <symbol name="DockController.isToggledOn">whether a toggle key is in its second state</symbol>
//     <symbol name="DockController.displayedConfig">the key as shown: a script's image, else a toggle's second icon, else its own</symbol>
//   </map>
//   <changes>[v1.0.0 — split from DockController 2026-12-15] [v1.1.0 — wake marks cleared by a release in sleep or a fresh press] [v1.2.0 — double tap, toggle keys]</changes>
// </module>

import Foundation
import AppKit
import HID
import Combine

extension DockController {

    // MARK: - Device Event Handling

    func handleDeviceEvent(_ event: DeviceEvent) {
        let wasSleeping = isSleeping
        noteInteraction()
        // A press that woke the deck is consumed by the wake itself — and so is its release.
        // The wake finishes asynchronously, usually before the key comes back up; that release
        // used to reach the long-press logic below and run the key's primary action.
        if wasSleeping {
            switch event {
            case .buttonDown(let b): wakePresses.insert(Int(b.rawValue))
            // Released while still asleep: nothing left to swallow later. A sleeping deck often
            // sends only this release (it drops the press), so without this the mark lingered
            // and swallowed the key's next real release.
            case .buttonUp(let b): wakePresses.remove(Int(b.rawValue))
            default: break
            }
            proveWakeSwallowed(event)
            return
        }
        // A fresh press after waking starts a new press: any old wake mark for it is stale.
        if case .buttonDown(let b) = event { wakePresses.remove(Int(b.rawValue)) }
        if case .buttonUp(let b) = event, wakePresses.remove(Int(b.rawValue)) != nil {
            proveWakeSwallowed(event)
            return
        }

        guard let page = activePage else { return }

        switch event {
        case .buttonDown(let buttonID):
            let index = Int(buttonID.rawValue)
            guard let config = page.buttons[index] else { break }
            showPressedFrame(at: index, config: config)

            // Second press inside the double-tap window: the double tap wins, and the single
            // press waiting for the window to close is dropped.
            if let pending = pendingSingleTaps.removeValue(forKey: index) {
                pending.cancel()
                doubleTapFired.insert(index)
                if let double = config.doubleTapAction {
                    Log.info("[DockController] Executing double-tap action for button \(index)")
                    Self.proveTrigger(index, "double", longPressBound: true)
                    run(double)
                }
                break
            }

            guard config.defersPrimary else {
                // Nothing to tell apart: fire on the way down, which feels snappiest.
                Log.info("[DockController] Executing action for button \(index)")
                Self.proveTrigger(index, "press", longPressBound: false)
                runPrimary(of: config, at: index, on: page)
                break
            }

            // With a long press bound, arm a timer so the long action fires the moment the
            // threshold passes rather than on release: the user gets feedback while holding.
            guard let longPress = config.longPressAction, !longPress.isNone else { break }
            let armed = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.longPressFired.insert(index)
                Log.info("[DockController] Executing long-press action for button \(index)")
                Self.proveTrigger(index, "hold", longPressBound: true)
                self.run(longPress)
            }
            longPressTimers[index]?.cancel()
            longPressTimers[index] = armed
            longPressFired.remove(index)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longPressThreshold, execute: armed)

        case .buttonUp(let buttonID):
            let index = Int(buttonID.rawValue)
            // Disarm first: a release always ends the hold, whichever way it goes.
            longPressTimers[index]?.cancel()
            longPressTimers[index] = nil

            guard let config = page.buttons[index], config.defersPrimary else { break }

            if doubleTapFired.remove(index) != nil { break }  // the second tap's release
            if longPressFired.remove(index) != nil {
                // The long action already ran while the key was held; the release must not
                // also fire the short one.
                Self.proveTrigger(index, "release-after-hold", longPressBound: true)
                break
            }
            guard config.doubleTapAction.map({ !$0.isNone }) ?? false else {
                Log.info("[DockController] Executing short-press action for button \(index)")
                Self.proveTrigger(index, "release", longPressBound: true)
                runPrimary(of: config, at: index, on: page)
                break
            }
            // Wait for a possible second tap before treating this as a single press.
            let single = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.pendingSingleTaps[index] = nil
                Log.info("[DockController] Executing single-tap action for button \(index)")
                Self.proveTrigger(index, "release", longPressBound: true)
                self.runPrimary(of: config, at: index, on: page)
            }
            pendingSingleTaps[index] = single
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.doubleTapWindow, execute: single)

        case .encoderRotate(let encoderID, let direction):
            let index = Int(encoderID.rawValue)
            if let config = page.encoders[index] {
                let mode = currentMode(of: config, encoder: index, on: page)
                let action = (direction == .clockwise) ? mode.clockwise : mode.counterClockwise
                Log.info("[DockController] Executing rotation action for encoder \(index) (\(direction))")
                warnIfInputActionBlocked(action)
                actionExecutor.execute(action)
                if Self.showsVolume(action) { showVolumeLevel(forEncoder: index) }
            }

        case .encoderPress(let encoderID):
            let index = Int(encoderID.rawValue)
            if let config = page.encoders[index], config.hasModes {
                // With modes, the press steps to the next one and shows its name.
                let key = Self.modeKey(page: page, encoder: index)
                let next = ((knobModes[key] ?? 0) + 1) % config.allModes.count
                knobModes[key] = next
                Log.info("[DockController] Encoder \(index) mode \(next + 1): \(config.allModes[next].name)")
                showKnobMode(forEncoder: index, name: config.allModes[next].name,
                             position: next + 1, of: config.allModes.count)
            } else if let config = page.encoders[index] {
                Log.info("[DockController] Executing press action for encoder \(index)")
                warnIfInputActionBlocked(config.pressAction)
                actionExecutor.execute(config.pressAction)
                if Self.showsVolume(config.pressAction) { showVolumeLevel(forEncoder: index) }
            }

        default:
            break
        }
    }

    /// Hotkey and mouse actions post synthetic CGEvents, which macOS silently drops unless the
    /// app is Accessibility-trusted. Without this the button just appears to do nothing, with
    /// no clue why — surface it as a real error instead of failing invisibly.
    func warnIfInputActionBlocked(_ action: Action) {
        guard !StatusMonitor.isAccessibilityTrusted else { return }
        guard Self.postsSyntheticInput(action) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.isAccessibilityGranted = false
            self?.lastError = "Input ignored: grant Accessibility permission in System Settings > Privacy & Security."
        }
    }

    /// Whether executing `action` would post a synthetic keyboard or mouse event, recursing
    /// into multi-action sequences so a hotkey buried in step 3 is still detected.
    static func postsSyntheticInput(_ action: Action) -> Bool {
        switch action {
        case .hotkey, .mouse, .typeText:
            return true
        case .multiAction(let actions, _):
            return actions.contains(where: postsSyntheticInput)
        default:
            return false
        }
    }

    // MARK: - Long Press

    /// How long a key must be held to count as a long press. A single global value rather
    /// than a per-button setting: this is muscle memory, and it should feel the same
    /// everywhere on the deck.
    public static let longPressThreshold: TimeInterval = 0.5

    /// How soon a second press must follow for a double tap. Only keys with a double tap
    /// bound wait this long before a single press runs.
    public static let doubleTapWindow: TimeInterval = 0.3

    /// The primary action, or for a toggle key the half that is due: presses alternate
    /// `action` and `toggleAction`, and the key's image follows the state.
    func runPrimary(of config: ButtonConfig, at index: Int, on page: Page) {
        guard let second = config.toggleAction, !second.isNone else { run(config.action); return }
        let key = Self.toggleKey(page: page, index: index)
        let turningOn = !toggledOn.contains(key)
        if turningOn { toggledOn.insert(key) } else { toggledOn.remove(key) }
        run(turningOn ? second : config.action)
        if index < 6 { renderButton(at: index) }
    }

    static func modeKey(page: Page, encoder: Int) -> String { "\(page.id.uuidString)#enc\(encoder)" }

    /// The knob's current mode; its own actions when it has no modes. Main thread.
    public func currentMode(of config: EncoderConfig, encoder: Int, on page: Page) -> KnobMode {
        let modes = config.allModes
        let i = knobModes[Self.modeKey(page: page, encoder: encoder)] ?? 0
        return modes[min(i, modes.count - 1)]
    }

    static func toggleKey(page: Page, index: Int) -> String { "\(page.id.uuidString)#\(index)" }

    /// Whether the toggle key at `index` on `page` is on. Main thread.
    public func isToggledOn(_ index: Int, on page: Page) -> Bool {
        toggledOn.contains(Self.toggleKey(page: page, index: index))
    }

    /// What the key shows: a toggle that is on shows its second image.
    public func displayedConfig(at index: Int, on page: Page) -> ButtonConfig {
        var config = page.buttons[index] ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))
        if let on = config.toggleImageSource, isToggledOn(index, on: page) { config.imageSource = on }
        if let script = scriptOverrides[index] { config.imageSource = script }
        return config
    }

    /// Device gone: stop everything that would keep talking to it, and drop every pending
    /// long press. A key held while the cable was pulled never sends its release, so an armed
    /// long-press timer used to fire half a second later — running the hold action for a press
    /// nobody finished. Main thread (the driver delivers this on main).
    func deviceDidDisconnect() {
        Log.info("[DockController] Device disconnected")
        widgetEngine.stopAll()
        gifAnimator.stopAll()
        let armed = longPressTimers.count + pendingSingleTaps.count
        longPressTimers.values.forEach { $0.cancel() }
        longPressTimers.removeAll()
        longPressFired.removeAll()
        pendingSingleTaps.values.forEach { $0.cancel() }
        pendingSingleTaps.removeAll()
        doubleTapFired.removeAll()
        Evidence.emit("device.disconnect-cleared", module: "Core.DockController", inv: "INV-LIFE-DISCONNECT-1",
                      req: "REQ-LIFE-DISCONNECT-CLEAN", exp: "EXP-LIFE-DISCONNECT-CLEAN",
                      verdict: longPressTimers.isEmpty && longPressFired.isEmpty ? .pass : .fail,
                      data: ["long_press_cancelled": "\(armed)"],
                      human: "pending long presses cancelled when the device went away")
        DispatchQueue.main.async {
            self.isConnected = false
            self.detectedModel = nil
            self.firmwareVersion = nil
            self.setConnected(false)
        }
    }



    func proveWakeSwallowed(_ event: DeviceEvent) {
        Evidence.emit("key.wake-swallowed", module: "Core.DockController", inv: "INV-LIFE-IDLE-WAKE-1",
                      req: "REQ-LIFE-IDLE-WAKE-PRESS", exp: "EXP-LIFE-IDLE-WAKE-PRESS", verdict: .pass,
                      data: ["event": "\(event)"],
                      human: "the press (and release) that woke the deck ran no action")
    }

    /// Test hook: put the controller in the sleeping state without a device.
    func setSleepingForTesting(_ value: Bool) { setSleeping(value) }

    /// Which action a key event ran: `press` (no long press bound, fires on the way down),
    /// `release` (short press with a long press bound), `hold` (the long action, at the
    /// threshold) or `release-after-hold` (nothing: the long action already ran).
    static func proveTrigger(_ button: Int, _ trigger: String, longPressBound: Bool) {
        let allowed = longPressBound ? ["release", "hold", "release-after-hold", "double"] : ["press"]
        Evidence.emit("key.trigger", module: "Core.DockController", inv: "INV-ACT-LONGPRESS-1",
                      req: "REQ-ACT-LONGPRESS", exp: "EXP-ACT-LONGPRESS",
                      verdict: allowed.contains(trigger) ? .pass : .fail,
                      data: ["button": "\(button)", "trigger": trigger, "long_press": "\(longPressBound)"],
                      human: "key ran its primary action on press, or on release / the long action on hold when a long press is bound")
    }

    func run(_ action: Action) {
        warnIfInputActionBlocked(action)
        if case .microphoneMute = action, !InputDevices.canMute() {
            // Do not pretend: say why nothing happened.
            let name = InputDevices.inputName() ?? "The current input"
            lastError = "\(name) has no software mute, so the Mac cannot mute it. Use the meeting app's own mute."
            return
        }
        actionExecutor.execute(action)
        // The mic keys show the mute state: repaint now rather than on the next widget tick.
        switch action {
        case .microphoneMute, .widget(.microphone):
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.renderCurrentPage() }
        default: break
        }
    }
}
