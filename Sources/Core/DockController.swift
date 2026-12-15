// <module id="Core.DockController" version="1.3.0" domain="DOM-LIFECYCLE" layer="LAY-ENGINE">
//   <purpose>Central controller: device lifecycle, active profile and page, input handling with long press, rendering to the device, idle sleep, auto-switching by frontmost app.</purpose>
//   <context>@Published state is main-thread only; render work snapshots it before hopping to renderQueue. A long press defers the primary action to release.</context>
//   <map>
//     <symbol name="DockController">Central controller coordinating HID hardware, active profiles, actions, widgets, OBS, and animations</symbol>
//     <symbol name="DockController.start">Initialize and start the Dock controller. Safe to call more than once — subsequent</symbol>
//     <symbol name="DockController.refreshNotificationWatch">Starts or stops notification polling to match what the current page actually shows</symbol>
//     <symbol name="DockController.ditherStyleDidChange">Repaints everything after the icon dither setting changes. GIF frames are keyed by the</symbol>
//     <symbol name="DockController.renderCurrentPage">Trigger re-rendering of all buttons for the current active page</symbol>
//     <symbol name="DockController.renderButton">Re-render a single button on the device</symbol>
//     <symbol name="DockController.previewImage">Renders exactly what would be pushed to a key, for the configurator's on-screen mockup</symbol>
//     <symbol name="DockController.copyButton">Copies a button's whole configuration — image, action, title, long press</symbol>
//     <symbol name="DockController.pasteButton">Pastes the copied configuration onto a button</symbol>
//     <symbol name="DockController.refreshIdleTimer">Starts (or restarts) the idle watchdog to match the current setting</symbol>
//     <symbol name="DockController.openFolder">Enters a folder page, remembering the page we came from</symbol>
//     <symbol name="DockController.closeFolder">Returns to whichever page opened the current folder</symbol>
//     <symbol name="DockController.switchProfile">- Parameter automatically: True when the switch was triggered by the frontmost app</symbol>
//     <symbol name="DockController.switchPage">public func switchPage(to index: Int) {</symbol>
//     <symbol name="DockController.updateButtonConfig">public func updateButtonConfig(at index: Int, config: ButtonConfig) {</symbol>
//     <symbol name="DockController.updateEncoderConfig">public func updateEncoderConfig(at index: Int, config: EncoderConfig) {</symbol>
//     <symbol name="DockController.addPage">Appends a new empty page to the active profile and switches to it</symbol>
//     <symbol name="DockController.addFolderPage">Creates a page intended to be used as a folder and returns its index</symbol>
//     <symbol name="DockController.deletePage">Deletes a page from the active profile, keeping the current page index in range</symbol>
//     <symbol name="DockController.clearButton">Blanks a single key on the device using the protocol's own clear command</symbol>
//     <symbol name="DockController.shutdownDevice">Clears the panel and puts the device to sleep. Called when the app quits so the deck</symbol>
//     <symbol name="DockController.createProfile">public func createProfile(name: String, appBundleID: String? = nil) {</symbol>
//     <symbol name="DockController.exportActiveProfile">Writes the active profile to `url` as shareable JSON</symbol>
//     <symbol name="DockController.exportProfile">Writes the profile at `index` to `url` as shareable JSON</symbol>
//     <symbol name="DockController.setAutoSwitchApp">Ties the profile at `index` to an application, or unties it with nil</symbol>
//     <symbol name="DockController.importProfile">Imports a profile from `url` and switches to it</symbol>
//     <symbol name="DockController.deleteProfile">public func deleteProfile(at index: Int) {</symbol>
//     <symbol name="DockController.setBrightness">public func setBrightness(_ value: Double) {</symbol>
//     <symbol name="DockController.toggleSleep">public func toggleSleep() {</symbol>
//     <symbol name="DockController.wakeAndRefresh">public func wakeAndRefresh() {</symbol>
//     <symbol name="DockController.setBootLogo">Load an image file, encode it for the device's boot logo (240x320, rotated), and</symbol>
//   </map>
//   <invariant id="INV-PROF-AUTOSWITCH-1" checks="REQ-PROF-AUTOSWITCH" accepts="EXP-PROF-AUTOSWITCH" proof="profile.autoswitch" logs="evidence"/>
//   <invariant id="INV-PROF-PAGE-REFS-1" checks="REQ-PROF-PAGE-REFS" accepts="EXP-PROF-PAGE-REFS" proof="page.references-remapped" logs="evidence"/>
//   <invariant id="INV-LIFE-DISCONNECT-1" checks="REQ-LIFE-DISCONNECT-CLEAN" accepts="EXP-LIFE-DISCONNECT-CLEAN" proof="device.disconnect-cleared" logs="evidence"/>
//   <invariant id="INV-ACT-LONGPRESS-1" checks="REQ-ACT-LONGPRESS" accepts="EXP-ACT-LONGPRESS" proof="key.trigger" logs="evidence"/>
//   <invariant id="INV-LIFE-SLEEP-1" checks="REQ-LIFE-SLEEP" accepts="EXP-LIFE-SLEEP" proof="device.slept" logs="evidence"/>
//   <invariant id="INV-LIFE-IDLE-WAKE-1" checks="REQ-LIFE-IDLE-WAKE-PRESS" accepts="EXP-LIFE-IDLE-WAKE-PRESS" proof="key.wake-swallowed" logs="evidence"/>
//   <invariant id="INV-LIFE-RESTORE-1" checks="REQ-LIFE-RESTORE" accepts="EXP-LIFE-RESTORE" proof="device.restored" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — key.trigger evidence for long press] [v1.2.0 — the release of a waking press is swallowed; sleep evidence] [v1.3.0 — one restore per wake]</changes>
// </module>

import Foundation
import AppKit
import HID
import Combine

/// Central controller coordinating HID hardware, active profiles, actions, widgets, OBS, and animations.
public class DockController: ObservableObject {

    // MARK: - Published State for SwiftUI

    @Published public var isConnected: Bool = false
    @Published public var detectedModel: DeviceModel? = nil
    @Published public var brightness: Double = SettingsStore.shared.brightness
    @Published public var isSleeping: Bool = false
    @Published public var profiles: [Profile] = []
    @Published public var activeProfileIndex: Int = 0
    @Published public var activeProfile: Profile? = nil
    @Published public var activePage: Page? = nil
    @Published public var isAccessibilityGranted: Bool = true
    /// Human-readable description of the most recent driver/device error, for simple UI surfacing.
    @Published public var lastError: String? = nil
    /// Bumped whenever something changes what the keys should look like *without* changing any
    /// button's configuration — a new deck theme, an OBS state change, a page or profile
    /// switch. The configurator's key previews watch it, since they have no other way to know
    /// their rendered output went stale.
    @Published public var previewRevision: Int = 0

    /// Button config held for pasting onto another key. Lives on the controller rather than
    /// in a view so it survives selecting a different button — which is the entire point, the
    /// inspector is destroyed and recreated per selection.
    @Published public var copiedButtonConfig: ButtonConfig? = nil
    /// Firmware version reported by the device, or nil when unknown/disconnected. Shown in the
    /// configurator's status pill — mostly useful when comparing behaviour against the
    /// reverse-engineered protocol, which is firmware-version dependent.
    @Published public var firmwareVersion: String? = nil

    // MARK: - Internal Components

    public let driver: AKP03HIDDriver
    public let profileManager: ProfileManager
    public let actionExecutor: ActionExecutor
    public let statusMonitor: StatusMonitor
    public let obsClient: OBSClient
    public let widgetEngine: WidgetEngine
    public let gifAnimator: GIFAnimator

    private var cancellables = Set<AnyCancellable>()
    private var renderQueue = DispatchQueue(label: "com.akp03dock.renderQueue", qos: .userInteractive)

    /// Lock-protected mirror of `isConnected`/`isSleeping`, safe to read from background
    /// queues (e.g. WidgetEngine/GIFAnimator frame callbacks) that must not touch `@Published`
    /// state directly, since those are only safe to read/write on the main thread.
    private let stateLock = NSLock()
    private var connectedMirror: Bool = false
    private var sleepingMirror: Bool = false

    /// Guards against `start()` running twice. The app starts the controller at launch, but
    /// older code also started it when the configurator window appeared; a second run would
    /// re-register every device/status callback and re-subscribe to OBS.
    private var hasStarted = false

    /// Shared instance. The controller owns the HID connection, so there must only ever be
    /// one — and the app delegate needs to reach it at launch, before any SwiftUI view exists.
    public static let shared = DockController()

    public init() {
        self.driver = AKP03HIDDriver()
        self.profileManager = ProfileManager()
        self.obsClient = OBSClient()
        self.actionExecutor = ActionExecutor(obsClient: obsClient)
        self.statusMonitor = StatusMonitor()
        self.widgetEngine = WidgetEngine()
        self.gifAnimator = GIFAnimator()
    }

    // MARK: - Lifecycle

    /// Initialize and start the Dock controller. Safe to call more than once — subsequent
    /// calls are ignored. Must be called on the main thread (it touches `@Published` state).
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        // 1. Load Profiles
        do {
            try profileManager.loadProfiles()
            self.profiles = profileManager.profiles
            self.activeProfileIndex = profileManager.activeProfileIndex
            self.activeProfile = profileManager.activeProfile
            self.activePage = profileManager.activePage
        } catch {
            print("[DockController] Failed to load profiles: \(error)")
        }

        // 2. Check Permissions
        self.isAccessibilityGranted = StatusMonitor.isAccessibilityTrusted
        // Logged explicitly because the failure mode is so misleading: when a TCC grant goes
        // stale (see scripts/build_app_bundle.sh — ad-hoc signatures pin the cdhash, which
        // changes on every rebuild), System Settings still shows the app as allowed while
        // every synthetic keystroke and scroll is silently dropped. This line is the fastest
        // way to tell "permission actually missing" apart from "action wired up wrong".
        print("[DockController] Accessibility trusted: \(self.isAccessibilityGranted)")
        if !self.isAccessibilityGranted {
            // Ask at launch rather than waiting for the user to open the configurator and
            // notice the banner. This app is headless — at login it shows no window at all,
            // so a permission that is only requested from a window is a permission that may
            // never get requested. macOS shows this prompt at most once per app.
            StatusMonitor.requestAccessibilityPermissions()
        }

        // 3. Setup Action Executor callbacks
        actionExecutor.onSwitchProfile = { [weak self] profileID in
            guard let self = self else { return }
            if let index = self.profiles.firstIndex(where: { $0.id == profileID }) {
                self.switchProfile(to: index)
            }
        }

        actionExecutor.onSwitchPage = { [weak self] pageIndex in
            // A plain page switch is "go here", not "go inside" — it leaves the folder stack
            // alone so a stray back button can't unwind a navigation the user never made.
            self?.switchPage(to: pageIndex)
        }

        actionExecutor.onOpenFolder = { [weak self] pageIndex in
            self?.openFolder(pageIndex: pageIndex)
        }

        actionExecutor.onFolderBack = { [weak self] in
            self?.closeFolder()
        }

        // 4. Setup Status Monitor (App switching & power)
        statusMonitor.onActiveAppChanged = { [weak self] bundleID in
            guard let self = self else { return }
            if let target = Self.profileSwitchTarget(forApp: bundleID,
                                                     profiles: self.profiles,
                                                     activeIndex: self.activeProfileIndex,
                                                     baseProfileID: self.baseProfileID) {
                print("[DockController] Auto-switching to \(self.profiles[target].name) for \(bundleID)")
                self.switchProfile(to: target, automatically: true)
            } else {
                // No profile change, but "launch app" keys show whether their app is frontmost,
                // so the indicators are now stale.
                self.renderCurrentPage()
            }
        }

        // An app quitting or launching changes what the status indicators should say, and
        // neither fires the activation notification on its own — quitting an app left its key
        // showing a dot for a process that no longer existed until something else was clicked.
        statusMonitor.onRunningAppsChanged = { [weak self] in
            self?.renderCurrentPage()
        }

        statusMonitor.onSystemWillSleep = { [weak self] in
            guard let self = self, self.isConnected else { return }
            print("[DockController] System sleeping: turning off display")
            self.widgetEngine.stopAll()
            self.gifAnimator.stopAll()
            do {
                try self.driver.sleep()
            } catch {
                self.reportError(error, context: "Failed to put device to sleep")
            }
            self.setSleeping(true)
        }

        statusMonitor.onSystemDidWake = { [weak self] in
            // macOS sends two wakes (system, then screens) about a second apart; restoring on
            // both re-initialised and repainted the deck twice. Only a deck that is asleep needs it.
            guard let self = self, self.isConnected, self.isSleeping else { return }
            print("[DockController] System woke: restoring display")
            self.wakeAndRefresh()
        }

        statusMonitor.onAccessibilityChanged = { [weak self] granted in
            self?.isAccessibilityGranted = granted
        }

        statusMonitor.start()

        refreshIdleTimer()
        refreshNotificationWatch()

        // 5. Setup Widget Engine & GIF Animator Callbacks
        // NOTE: these fire on WidgetEngine's/GIFAnimator's own private background queues (not
        // `renderQueue` and not main), so they must never touch `@Published` state directly.
        // They read the lock-protected mirror instead of `self.isConnected`/`self.isSleeping`.
        widgetEngine.onWidgetFrameReady = { [weak self] buttonIndex, jpegData in
            guard let self = self, self.safeIsConnected, !self.safeIsSleeping else { return }
            do {
                try self.driver.setButtonImage(UInt8(buttonIndex), jpegData: jpegData)
                try self.driver.flush()
            } catch {
                self.reportError(error, context: "Failed to update widget on button \(buttonIndex)")
            }
        }

        gifAnimator.onFrameReady = { [weak self] buttonIndex, jpegData in
            guard let self = self, self.safeIsConnected, !self.safeIsSleeping else { return }
            do {
                try self.driver.setButtonImage(UInt8(buttonIndex), jpegData: jpegData)
                try self.driver.flush()
            } catch {
                self.reportError(error, context: "Failed to update GIF frame on button \(buttonIndex)")
            }
        }

        // 6. Subscribe to OBS State changes for dynamic button indicators
        obsClient.$isRecording
            .combineLatest(obsClient.$isStreaming, obsClient.$currentScene)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.renderCurrentPage()
            }
            .store(in: &cancellables)

        // 7. Setup HID Driver Events
        driver.onDeviceConnected = { [weak self] model in
            guard let self = self else { return }
            print("[DockController] Device connected: \(model)")
            DispatchQueue.main.async {
                self.isConnected = true
                self.detectedModel = model
                self.setSleeping(false)
                self.setConnected(true)

                // Snapshot the state we need on the main thread before hopping to the
                // background render queue, so the background closure never reads
                // `@Published` properties directly.
                let brightness = self.brightness
                let page = self.activePage
                let rotate = model.requiresImageRotation
                let imageSize = model.buttonImageResolution
                let plans = page.map { self.renderPlans(for: $0) } ?? [:]

                self.renderQueue.async {
                    self.reinitializeDeviceAndRender(brightness: brightness, page: page, plans: plans,
                                                     rotate: rotate, imageSize: imageSize)
                }
            }
        }

        driver.onDeviceDisconnected = { [weak self] in
            self?.deviceDidDisconnect()
        }

        driver.onEvent = { [weak self] event in
            self?.handleDeviceEvent(event)
        }

        // 8. Auto-connect to OBS if it was configured in a previous session, so OBS buttons
        // and status dots work after a login-launch without opening the configurator.
        obsClient.connectIfConfigured()

        // 9. Start HID Driver
        driver.start()
    }

    /// Key image size for the connected model, falling back to the AKP03/AKP03E size when no
    /// device is attached. Previously the render path hardcoded `ImageRenderer.defaultSize`,
    /// so `DeviceModel.buttonImageResolution` existed but was never consulted — meaning any
    /// model with a different cell size (the AKP03R Rev 2 uses 64) would have rendered wrong.
    /// NOTE: reads `@Published detectedModel`, so it is only safe on the main thread. Every
    /// background render path snapshots it into a local alongside `rotate` before hopping to
    /// `renderQueue` — see the threading rules in ARCHITECTURE.md.
    private var imageSize: Int {
        detectedModel?.buttonImageResolution ?? ImageRenderer.defaultSize
    }

    /// Converts a brightness percentage to the protocol's `UInt8`.
    ///
    /// `UInt8(someDouble)` *traps* (hard crash, not a throw) for anything outside 0...255 or
    /// for NaN, and this value ultimately comes from user defaults and a SwiftUI slider
    /// binding, so it is clamped here rather than trusted.
    private static func clampBrightness(_ value: Double) -> UInt8 {
        guard value.isFinite else { return 80 }
        return UInt8(max(0.0, min(100.0, value)))
    }

    // MARK: - Error Reporting

    /// Log an error and surface it via `lastError` for simple UI display.
    /// Safe to call from any thread.
    private func reportError(_ error: Error, context: String) {
        let message = "\(context): \(error.localizedDescription)"
        print("[DockController] \(message)")
        DispatchQueue.main.async { [weak self] in
            self?.lastError = message
        }
    }

    // MARK: - Thread-safe connection/sleep mirror

    /// Must be called on the main thread (mirrors the `@Published` write).
    private func setConnected(_ value: Bool) {
        stateLock.lock()
        connectedMirror = value
        stateLock.unlock()
    }

    /// Must be called on the main thread; also updates the `@Published isSleeping` property.
    private func setSleeping(_ value: Bool) {
        if value && !isSleeping {
            Evidence.emit("device.slept", module: "Core.DockController", inv: "INV-LIFE-SLEEP-1",
                          req: "REQ-LIFE-SLEEP", exp: "EXP-LIFE-SLEEP", verdict: .pass,
                          data: ["connected": "\(isConnected)"],
                          human: "deck blanked and live updates stopped")
        }
        isSleeping = value
        stateLock.lock()
        sleepingMirror = value
        stateLock.unlock()
    }

    private var safeIsConnected: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return connectedMirror
    }

    private var safeIsSleeping: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return sleepingMirror
    }

    // MARK: - Device Event Handling

    func handleDeviceEvent(_ event: DeviceEvent) {
        let wasSleeping = isSleeping
        noteInteraction()
        // A press that woke the deck is consumed by the wake itself — and so is its release.
        // The wake finishes asynchronously, usually before the key comes back up; that release
        // used to reach the long-press logic below and run the key's primary action.
        if wasSleeping {
            if case .buttonDown(let b) = event { wakePresses.insert(Int(b.rawValue)) }
            proveWakeSwallowed(event)
            return
        }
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

            guard let longPress = config.longPressAction, !longPress.isNone else {
                // No long press bound: fire immediately on the way down, which feels snappier
                // and is how every key behaved before long-press existed.
                print("[DockController] Executing action for button \(index)")
                Self.proveTrigger(index, "press", longPressBound: false)
                run(config.action)
                break
            }

            // With a long press bound, the primary action has to wait for release — there is
            // no way to know a press is short until it ends. Meanwhile, arm a timer so the
            // long action fires the moment the threshold passes rather than on release: it
            // gives the user feedback while they are still holding, instead of leaving them
            // guessing how long is long enough.
            let armed = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.longPressFired.insert(index)
                print("[DockController] Executing long-press action for button \(index)")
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

            guard let config = page.buttons[index],
                  let longPress = config.longPressAction, !longPress.isNone else { break }

            if longPressFired.remove(index) != nil {
                // The long action already ran while the key was held; the release must not
                // also fire the short one.
                Self.proveTrigger(index, "release-after-hold", longPressBound: true)
                break
            }
            print("[DockController] Executing short-press action for button \(index)")
            Self.proveTrigger(index, "release", longPressBound: true)
            run(config.action)

        case .encoderRotate(let encoderID, let direction):
            let index = Int(encoderID.rawValue)
            if let config = page.encoders[index] {
                let action = (direction == .clockwise) ? config.clockwiseAction : config.counterClockwiseAction
                print("[DockController] Executing rotation action for encoder \(index) (\(direction))")
                warnIfInputActionBlocked(action)
                actionExecutor.execute(action)
            }

        case .encoderPress(let encoderID):
            let index = Int(encoderID.rawValue)
            if let config = page.encoders[index] {
                print("[DockController] Executing press action for encoder \(index)")
                warnIfInputActionBlocked(config.pressAction)
                actionExecutor.execute(config.pressAction)
            }

        default:
            break
        }
    }

    /// Hotkey and mouse actions post synthetic CGEvents, which macOS silently drops unless the
    /// app is Accessibility-trusted. Without this the button just appears to do nothing, with
    /// no clue why — surface it as a real error instead of failing invisibly.
    private func warnIfInputActionBlocked(_ action: Action) {
        guard !StatusMonitor.isAccessibilityTrusted else { return }
        guard Self.postsSyntheticInput(action) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.isAccessibilityGranted = false
            self?.lastError = "Input ignored: grant Accessibility permission in System Settings > Privacy & Security."
        }
    }

    /// Whether executing `action` would post a synthetic keyboard or mouse event, recursing
    /// into multi-action sequences so a hotkey buried in step 3 is still detected.
    private static func postsSyntheticInput(_ action: Action) -> Bool {
        switch action {
        case .hotkey, .mouse:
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

    /// Device gone: stop everything that would keep talking to it, and drop every pending
    /// long press. A key held while the cable was pulled never sends its release, so an armed
    /// long-press timer used to fire half a second later — running the hold action for a press
    /// nobody finished. Main thread (the driver delivers this on main).
    func deviceDidDisconnect() {
        print("[DockController] Device disconnected")
        widgetEngine.stopAll()
        gifAnimator.stopAll()
        let armed = longPressTimers.count
        longPressTimers.values.forEach { $0.cancel() }
        longPressTimers.removeAll()
        longPressFired.removeAll()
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

    /// Armed long-press timers, keyed by button index. Main thread only.
    private var longPressTimers: [Int: DispatchWorkItem] = [:]
    /// Buttons whose long-press action already fired during the current hold, so the
    /// subsequent release doesn't also fire the short action.
    private var longPressFired: Set<Int> = []

    /// Runs an action, first warning if it needs Accessibility permission we don't have.
    /// Keys whose press woke the deck; their release is swallowed too.
    private var wakePresses: Set<Int> = []

    private func proveWakeSwallowed(_ event: DeviceEvent) {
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
    private static func proveTrigger(_ button: Int, _ trigger: String, longPressBound: Bool) {
        let allowed = longPressBound ? ["release", "hold", "release-after-hold"] : ["press"]
        Evidence.emit("key.trigger", module: "Core.DockController", inv: "INV-ACT-LONGPRESS-1",
                      req: "REQ-ACT-LONGPRESS", exp: "EXP-ACT-LONGPRESS",
                      verdict: allowed.contains(trigger) ? .pass : .fail,
                      data: ["button": "\(button)", "trigger": trigger, "long_press": "\(longPressBound)"],
                      human: "key ran its primary action on press, or on release / the long action on hold when a long press is bound")
    }

    private func run(_ action: Action) {
        warnIfInputActionBlocked(action)
        actionExecutor.execute(action)
    }

    // MARK: - Automatic Profile Switching

    /// The profile the deck returns to when an app-specific one stops applying. Set by any
    /// switch the user makes deliberately; automatic switches leave it alone.
    private var baseProfileID: UUID?

    /// Which profile should be active now that `bundleID` is frontmost, or nil to stay put.
    ///
    /// Pure and static so the rule can be tested without a device, a profile store, or a
    /// running app.
    ///
    /// Two cases, and the second is the one that is easy to forget: an app-specific profile has
    /// to be switched *away* from as well as to. The deck's keys send keystrokes to whatever
    /// application is frontmost, so leaving a DaVinci Resolve page up after switching to Finder
    /// means its next press sends ⌘B to Finder.
    static func profileSwitchTarget(forApp bundleID: String,
                                    profiles: [Profile],
                                    activeIndex: Int,
                                    baseProfileID: UUID?) -> Int? {
        let target = decideProfileSwitch(forApp: bundleID, profiles: profiles,
                                         activeIndex: activeIndex, baseProfileID: baseProfileID)
        // The keys type into the frontmost app, so after the decision the profile on screen must
        // be that app's own or one tied to no app — unless no such profile exists at all.
        let shown = target ?? activeIndex
        let owner = profiles.indices.contains(shown) ? profiles[shown].appBundleIdentifier : nil
        let ok = owner == nil || owner == bundleID || !profiles.contains { $0.appBundleIdentifier == nil }
        Evidence.emit("profile.autoswitch", module: "Core.DockController", inv: "INV-PROF-AUTOSWITCH-1",
                      req: "REQ-PROF-AUTOSWITCH", exp: "EXP-PROF-AUTOSWITCH", verdict: ok ? .pass : .fail,
                      data: ["app": bundleID, "shown": owner ?? "-", "switch": target.map(String.init) ?? "none"],
                      human: "profile on screen matches the frontmost app or belongs to none")
        return target
    }

    private static func decideProfileSwitch(forApp bundleID: String,
                                            profiles: [Profile],
                                            activeIndex: Int,
                                            baseProfileID: UUID?) -> Int? {
        // 1. A profile claims this app.
        if let target = profiles.firstIndex(where: { $0.appBundleIdentifier == bundleID }) {
            return target == activeIndex ? nil : target
        }

        // 2. Nothing claims it, and what's on screen belongs to an app that isn't frontmost.
        guard profiles.indices.contains(activeIndex),
              profiles[activeIndex].appBundleIdentifier != nil else { return nil }

        // Return to the last deliberately chosen profile, as long as it isn't itself tied to an
        // app — one that is would only be switched away from again on the next app change.
        if let id = baseProfileID,
           let index = profiles.firstIndex(where: { $0.id == id }),
           profiles[index].appBundleIdentifier == nil {
            return index == activeIndex ? nil : index
        }

        // Otherwise the first unattached profile, which is the closest thing to a home page.
        guard let fallback = profiles.firstIndex(where: { $0.appBundleIdentifier == nil }),
              fallback != activeIndex else { return nil }
        return fallback
    }

    // MARK: - Key Rendering Plan

    /// Everything a background render needs to draw one key, snapshotted on the main thread.
    ///
    /// This type exists because of a bug it now makes impossible. The status indicator's colour
    /// is computed *outside* `ImageRenderer` and passed in as a parameter, so any render path
    /// that assembled its own `ImageRenderer.render(...)` call silently omitted it. Four of the
    /// six call sites did: pressing a key restored it *without* its status dot, and the dot
    /// stayed gone until the next full-page render.
    ///
    /// Building the plan also forces the main-thread reads (`obsClient`, `activeProfile`,
    /// `NSWorkspace`, `detectedModel`) to happen where they are allowed, instead of on the
    /// render queue where they had drifted.
    struct KeyRenderPlan {
        let config: ButtonConfig
        let statusColor: NSColor?
        let size: Int
        let rotate: Bool

        /// - Parameter pressScale: `1.0` for the normal frame; smaller for a press or bounce.
        func image(pressScale: CGFloat = 1.0) -> Data? {
            ImageRenderer.render(source: config.imageSource,
                                 title: config.title,
                                 size: size,
                                 statusColor: statusColor,
                                 rotate: rotate,
                                 pressScale: pressScale)
        }
    }

    /// Snapshots what is needed to render one key. **Must be called on the main thread.**
    private func renderPlan(for config: ButtonConfig) -> KeyRenderPlan {
        KeyRenderPlan(config: config,
                      statusColor: statusIndicatorColor(for: config.action),
                      size: imageSize,
                      rotate: detectedModel?.requiresImageRotation ?? false)
    }

    /// Snapshots plans for every display key on a page. **Must be called on the main thread.**
    private func renderPlans(for page: Page) -> [Int: KeyRenderPlan] {
        var plans: [Int: KeyRenderPlan] = [:]
        for index in 0..<6 {
            let config = page.buttons[index] ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))
            plans[index] = renderPlan(for: config)
        }
        return plans
    }

    // MARK: - Notification Watching

    /// How often to look for new notifications. Fast enough that a key reacting to a message
    /// still feels like a reaction; slow enough that walking the Dock's accessibility tree
    /// stays free. Nothing polls at all unless a key on the current page shows an app icon.
    private static let notificationPollInterval: TimeInterval = 3.0

    /// Badge counts as of the last poll, keyed by bundle identifier. Used to tell a *new*
    /// notification from one that was already there.
    private var lastKnownBadges: [String: Int] = [:]
    /// Suppresses the animation on the first poll after the watched set changes. Seeing five
    /// unread messages for the first time is not five messages arriving.
    private var hasBadgeBaseline = false
    private var notificationTimer: Timer?

    /// The set currently being polled, so an unchanged page can be recognised and left alone.
    private var watchedBundleIdentifiers: Set<String> = []

    /// Bundle identifiers shown as app icons on the current page — the only ones worth polling.
    private var bundleIdentifiersOnPage: Set<String> {
        guard let page = activePage else { return [] }
        return Set(page.buttons.values.compactMap { config in
            if case .appIcon(let bundleID) = config.imageSource { return bundleID }
            return nil
        })
    }

    /// Starts or stops notification polling to match what the current page actually shows.
    ///
    /// **Idempotent by design.** This is called from `renderCurrentPage`, which fires on every
    /// OBS state change; resetting the baseline each time would mean no notification was ever
    /// seen as new, and the bounce would never play. Only an actual change to the watched set
    /// restarts anything.
    public func refreshNotificationWatch() {
        let wanted = bundleIdentifiersOnPage
        guard wanted != watchedBundleIdentifiers else { return }
        watchedBundleIdentifiers = wanted

        notificationTimer?.invalidate()
        notificationTimer = nil
        // The previous baseline describes apps we may no longer be watching, and any newly
        // watched app has never been sampled.
        hasBadgeBaseline = false

        guard !wanted.isEmpty else { return }

        let timer = Timer.scheduledTimer(withTimeInterval: Self.notificationPollInterval,
                                         repeats: true) { [weak self] _ in
            self?.pollNotifications()
        }
        RunLoop.main.add(timer, forMode: .common)
        notificationTimer = timer
        pollNotifications()
    }

    /// Looks for badge changes and reacts to them.
    ///
    /// A count going **up** is a new notification: the key bounces to catch the eye, the way
    /// the Dock bounces an icon. Any other change — the count dropping, or the badge clearing
    /// because the messages were read — just redraws the key so the number stays truthful.
    private func pollNotifications() {
        guard isConnected, !isSleeping, let page = activePage else { return }

        var sawIncrease = false
        var changed = false
        /// Keys already animated this round, so two sources can't bounce the same key twice.
        var bounced: Set<Int> = []

        for (index, config) in page.buttons {
            guard index < 6, case .appIcon(let bundleID) = config.imageSource else { continue }

            let current = DockBadgeReader.shared.badgeCount(forBundleIdentifier: bundleID) ?? 0
            let previous = lastKnownBadges[bundleID] ?? 0
            guard current != previous else { continue }

            lastKnownBadges[bundleID] = current
            changed = true

            if current > previous, hasBadgeBaseline {
                sawIncrease = true
                print("[DockController] \(bundleID) badge \(previous) -> \(current)")
                playAttentionBounce(at: index, config: config)
                bounced.insert(index)
            }
        }

        // The first poll only establishes what was already on screen.
        hasBadgeBaseline = true

        // A bounce ends by redrawing the key itself, so only redraw here when nothing bounced.
        if changed && !sawIncrease && bounced.isEmpty {
            renderCurrentPage()
        }
    }

    /// Briefly pulses a key to announce a new notification.
    ///
    /// A scale pulse rather than a colour flash, for the same reason the Dock bounces rather
    /// than tinting: motion is what the eye catches in peripheral vision, and it does not
    /// require inventing a colour that has to work against every theme and every app icon.
    ///
    /// Must be called on the main thread.
    private func playAttentionBounce(at index: Int, config: ButtonConfig) {
        guard index < 6, isConnected, !isSleeping else { return }
        let plan = renderPlan(for: config)

        // Two dips, then back to normal. Slower than the press animation: a press confirms
        // something the user just did, while this has to catch attention that is elsewhere.
        let frames: [(delay: TimeInterval, scale: CGFloat)] = [
            (0.00, 0.84), (0.16, 1.0), (0.32, 0.84), (0.48, 1.0)
        ]

        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.cancelPendingKeyRestores(forButton: index)

            for frame in frames {
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.safeIsConnected, !self.safeIsSleeping else { return }
                    guard let data = plan.image(pressScale: frame.scale) else { return }
                    try? self.driver.setButtonImage(UInt8(index), jpegData: data)
                    try? self.driver.flush()
                }
                // The last frame owns the slot, so a press mid-bounce cancels the rest of it.
                self.pendingKeyRestores[index] = work
                self.renderQueue.asyncAfter(deadline: .now() + frame.delay, execute: work)
            }
        }
    }

    // MARK: - Press Animation

    /// How far the cell's content shrinks while held. Small on purpose: it should read as
    /// tactile feedback, not as the icon changing.
    private static let pressAnimationScale: CGFloat = 0.82

    /// How long the shrunken frame stays up.
    ///
    /// The animation is deliberately a brief flash rather than something that tracks the hold:
    /// the device does report releases, so shrinking for the whole hold is possible, but it
    /// reads as the icon being stuck rather than as feedback. Tuned on hardware: 0.13s was too
    /// quick to register at a glance, 0.26s overshot. Applies uniformly to all six display
    /// keys — the three side buttons have no screen to animate.
    private static let pressAnimationDuration: TimeInterval = 0.2

    /// Pending deferred redraws of a key, by button index — the press animation's restore and
    /// the frames of a notification bounce both live here, so either cancels the other. Only touched on `renderQueue`,
    /// which is serial, so no extra locking is needed.
    private var pendingKeyRestores: [Int: DispatchWorkItem] = [:]

    /// Briefly shrinks a key's image when it is pressed, then restores it.
    ///
    /// Fires once per press: presses and releases arrive with the same action code and are
    /// separated by `InputEventPairer`, so this used to run twice per press — once going down
    /// and once coming back up.
    ///
    /// Must be called on the main thread (it reads `@Published` state to snapshot it).
    ///
    /// Known limitation: on a button showing an animated GIF, the animator's own 20 Hz tick
    /// overwrites the pressed frame almost immediately, so nothing is visible there. Live
    /// widgets tick at 1 Hz and are fine.
    private func showPressedFrame(at index: Int, config: ButtonConfig) {
        // Side buttons (6-8) have no screen to animate.
        guard index < 6, isConnected, !isSleeping else { return }
        let plan = renderPlan(for: config)

        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.cancelPendingKeyRestores(forButton: index)

            guard let pressed = plan.image(pressScale: Self.pressAnimationScale) else { return }

            do {
                try self.driver.setButtonImage(UInt8(index), jpegData: pressed)
                try self.driver.flush()
            } catch {
                // A failed press animation is cosmetic — don't spam `lastError` for it.
                print("[DockController] Press animation failed on button \(index): \(error)")
                return
            }

            let restore = DispatchWorkItem { [weak self] in
                self?.pushNormalFrame(at: index, plan: plan)
            }
            self.pendingKeyRestores[index] = restore
            self.renderQueue.asyncAfter(deadline: .now() + Self.pressAnimationDuration,
                                        execute: restore)
        }
    }

    /// Cancels every pending press-animation restore, or just one button's.
    ///
    /// A restore captures the button config as it was **at the moment of the press** and
    /// repaints it 0.2s later. Anything that changes what the key should be showing in the
    /// meantime therefore has to cancel it, or the stale frame lands on top of the new one.
    ///
    /// The case that made this obvious: pressing a key bound to "open folder" switched the
    /// page immediately, then the restore painted the *previous* page's icon back over the
    /// new one — and if the new page's key wasn't a live widget, nothing ever repainted it,
    /// so the wrong icon simply stayed there.
    ///
    /// Must be called on `renderQueue`, which is serial — that ordering is what guarantees the
    /// cancel beats the scheduled work item.
    private func cancelPendingKeyRestores(forButton index: Int? = nil) {
        if let index = index {
            pendingKeyRestores[index]?.cancel()
            pendingKeyRestores[index] = nil
        } else {
            for (_, work) in pendingKeyRestores { work.cancel() }
            pendingKeyRestores.removeAll()
        }
    }

    /// Renders and pushes a key's unmodified image. Must be called on `renderQueue`.
    private func pushNormalFrame(at index: Int, plan: KeyRenderPlan) {
        pendingKeyRestores[index] = nil
        guard safeIsConnected, !safeIsSleeping else { return }
        guard let normal = plan.image() else { return }
        try? driver.setButtonImage(UInt8(index), jpegData: normal)
        try? driver.flush()
    }

    // MARK: - Device (Re)Initialization

    /// Reinitialize the device (initialize -> clear -> set brightness -> render current page)
    /// and render the given page. Must be called on `renderQueue`. `brightness`, `page`, and
    /// `rotate` must be snapshotted on the main thread by the caller before hopping to
    /// `renderQueue`.
    private func reinitializeDeviceAndRender(brightness: Double, page: Page?, plans: [Int: KeyRenderPlan],
                                            rotate: Bool, imageSize: Int) {
        do {
            try driver.initialize()

            // Wipe the panel before drawing. The AKP03 is one continuous 320x240 screen that
            // the firmware carves into 60x60 key cells, and the boot logo is painted across
            // the entire panel — including the gaps between cells, which key images can never
            // reach. Without this, boot-logo remnants stay visible around every icon for the
            // whole session (the CLI tool always cleared; this path previously did not).
            try driver.clearAllButtons()
            try driver.flush()

            try driver.setBrightness(Self.clampBrightness(brightness))

            // Feature-report read: synchronous IOKit I/O, so it stays on `renderQueue` and
            // only the result crosses back to the main thread.
            if let version = try? driver.getFirmwareVersion() {
                DispatchQueue.main.async { [weak self] in self?.firmwareVersion = version }
            }

            if let page = page {
                renderCurrentPageSync(page: page, plans: plans, rotate: rotate, imageSize: imageSize)
            }
            Evidence.emit("device.restored", module: "Core.DockController", inv: "INV-LIFE-RESTORE-1",
                          req: "REQ-LIFE-RESTORE", exp: "EXP-LIFE-RESTORE", verdict: page == nil ? .fail : .pass,
                          data: ["page": page?.name ?? "-", "keys": "\(plans.count)", "brightness": "\(Int(brightness))"],
                          human: "device initialised, cleared and repainted with the active page")
        } catch {
            reportError(error, context: "Device re-initialization failed")
            Evidence.emit("device.restored", module: "Core.DockController", inv: "INV-LIFE-RESTORE-1",
                          req: "REQ-LIFE-RESTORE", exp: "EXP-LIFE-RESTORE", verdict: .fail,
                          data: ["error": "\(error)"], human: "device could not be restored")
        }
    }

    // MARK: - Rendering

    /// Repaints everything after the icon dither setting changes. GIF frames are keyed by the
    /// style, so the full-page render re-decodes them instead of keeping the old filter.
    public func ditherStyleDidChange() {
        renderCurrentPage()
    }

    /// Trigger re-rendering of all buttons for the current active page.
    public func renderCurrentPage() {
        // Every caller of this is, by definition, a "the keys should look different now" event,
        // which makes it exactly the right place to invalidate the on-screen previews.
        previewRevision &+= 1

        // The set of app icons on screen may have changed with the page; this no-ops when it
        // hasn't.
        refreshNotificationWatch()

        // Snapshot `@Published` state on the main thread (this method is always invoked from
        // the main thread by callers) before capturing it into the background closure.
        let connected = isConnected
        let page = activePage
        let rotate = detectedModel?.requiresImageRotation ?? false
        let imageSize = self.imageSize
        let plans = page.map { renderPlans(for: $0) } ?? [:]
        renderQueue.async { [weak self] in
            guard let self = self, connected, let page = page else { return }
            self.renderCurrentPageSync(page: page, plans: plans, rotate: rotate, imageSize: imageSize)
        }
    }

    /// - Parameter plans: Snapshotted on the main thread by the caller. The status colour they
    ///   carry is derived from `obsClient`, `activeProfile` and `NSWorkspace`, none of which may
    ///   be read from this queue — computing it here, as this used to, read `@Published` state
    ///   off the main thread.
    private func renderCurrentPageSync(page: Page, plans: [Int: KeyRenderPlan],
                                       rotate: Bool, imageSize: Int) {
        // A full-page render is the newest truth about every key, so nothing scheduled before
        // it may paint over the result.
        cancelPendingKeyRestores()

        // Only the 6 display buttons have a screen to push an image to. The 3 side
        // buttons (indices 6-8) are plain push-buttons — their action is looked up
        // directly from `page.buttons` in `handleDeviceEvent` on press, independent
        // of this render loop.
        let maxButtons = 6
        var activeWidgets: [Int: WidgetType] = [:]
        var firstRenderError: Error? = nil

        for index in 0..<maxButtons {
            let config = page.buttons[index] ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))

            // Check for GIF animations
            if case .animatedGIF(let path) = config.imageSource {
                gifAnimator.setAnimation(filePath: path, forButton: index, resolution: imageSize, rotate: rotate)
                continue
            } else {
                gifAnimator.removeAnimation(forButton: index)
            }

            // Check for Dynamic Widgets
            if case .dynamicWidget(let widgetType) = config.imageSource {
                activeWidgets[index] = widgetType
            }

            if let jpegData = plans[index]?.image() {
                do {
                    try driver.setButtonImage(UInt8(index), jpegData: jpegData)
                } catch {
                    if firstRenderError == nil { firstRenderError = error }
                }
            }
        }

        do {
            try driver.flush()
        } catch {
            if firstRenderError == nil { firstRenderError = error }
        }

        if let error = firstRenderError {
            reportError(error, context: "Failed to render page")
        }

        // Update active widget subscriber
        widgetEngine.setActiveWidgets(activeWidgets, rotate: rotate)
    }

    /// Re-render a single button on the device.
    public func renderButton(at index: Int) {
        let connected = isConnected
        let page = activePage
        let config = page?.buttons[index] ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))
        let plan = renderPlan(for: config)
        let rotate = plan.rotate
        let imageSize = plan.size
        renderQueue.async { [weak self] in
            guard let self = self, connected, page != nil else { return }
            self.cancelPendingKeyRestores(forButton: index)

            if case .animatedGIF(let path) = config.imageSource {
                self.gifAnimator.setAnimation(filePath: path, forButton: index, resolution: imageSize, rotate: rotate)
                self.widgetEngine.updateWidget(forButton: index, widgetType: nil, rotate: rotate)
                return
            } else {
                self.gifAnimator.removeAnimation(forButton: index)
            }

            // Keep the widget engine's per-button tracking in sync with this single-button
            // edit — otherwise its next periodic tick would overwrite the frame pushed below
            // with a stale widget type (see `updateWidget`'s doc comment).
            if case .dynamicWidget(let widgetType) = config.imageSource {
                self.widgetEngine.updateWidget(forButton: index, widgetType: widgetType, rotate: rotate)
            } else {
                self.widgetEngine.updateWidget(forButton: index, widgetType: nil, rotate: rotate)
            }

            if let jpegData = plan.image() {
                do {
                    try self.driver.setButtonImage(UInt8(index), jpegData: jpegData)
                    try self.driver.flush()
                } catch {
                    self.reportError(error, context: "Failed to render button \(index)")
                }
            }
        }
    }

    // MARK: - Dynamic Button Feedback

    /// Colour for a button's status dot, for actions whose target has an observable state.
    ///
    /// Generalises the OBS recording/streaming indicator to any action we can cheaply check.
    /// The constraint is "cheaply": this runs inside the per-key render loop, so anything that
    /// blocks — a shell-out, a network call, an AppleScript round trip — is not eligible. That
    /// rules out reflecting the state of `shellCommand` targets, which is why only app-based
    /// actions get an indicator here.
    ///
    /// Returns nil for actions with no meaningful state, which renders no dot at all.
    /// **Main thread only** — reads `obsClient`, `activeProfile` and `NSWorkspace`. Reach it
    /// through `renderPlan(for:)` rather than calling it from a render path.
    /// Indicator colours, in the panel palette: the accent for "live / in front", ink for "the
    /// current one". Recording and muted stay red — those are warnings, not states.
    static var indicatorActive: NSColor { ImageRenderer.theme.clockAccent.nsColor }
    static var indicatorCurrent: NSColor { ImageRenderer.theme.foreground.nsColor }

    private func statusIndicatorColor(for action: Action) -> NSColor? {
        switch action {
        case .obs(let obsAction):
            // OBS was the original case this whole mechanism existed for.
            switch obsAction {
            case .toggleRecord:  return obsClient.isRecording ? .systemRed : nil
            case .toggleStream:  return obsClient.isStreaming ? Self.indicatorActive : nil
            case .toggleAudioMute(let source):
                return obsClient.mutedInputs.contains(source) ? .systemRed : nil
            case .switchScene(let scene):
                return obsClient.currentScene == scene ? Self.indicatorCurrent : nil
            }

        case .launchApp(let bundleIdentifier):
            // Accent when the app is frontmost, dim when merely running: "this is what you're
            // looking at" and "this is open" are different answers to different questions.
            guard let app = NSWorkspace.shared.runningApplications
                .first(where: { $0.bundleIdentifier == bundleIdentifier }) else { return nil }
            return app.isActive ? Self.indicatorActive : NSColor(calibratedWhite: 0.55, alpha: 1.0)

        case .switchProfile(let profileID):
            return activeProfile?.id == profileID ? Self.indicatorCurrent : nil

        case .switchPage(let pageIndex), .openFolder(let pageIndex):
            return activeProfile?.currentPageIndex == pageIndex ? Self.indicatorCurrent : nil

        case .widget(.nowPlaying):
            guard let track = NowPlayingProvider.shared.snapshot else { return nil }
            return track.isPlaying ? Self.indicatorActive : nil

        default:
            return nil
        }
    }

    // MARK: - Preview Rendering

    /// Renders exactly what would be pushed to a key, for the configurator's on-screen mockup.
    ///
    /// Deliberately the **same code path** as the device render — same `ImageRenderer`, same
    /// image source, same status indicator — so the preview cannot drift from reality. The
    /// mockup previously drew its own approximation of each key (a SwiftUI symbol here, the
    /// word "GIF" there), which meant it showed the user's intent rather than the result.
    ///
    /// Three deliberate differences:
    /// - **Not rotated.** The 90° rotation is a quirk of the device's portrait framebuffer;
    ///   applying it here would show every icon on its side.
    /// - **No centering nudge.** That offset exists so content *appears* centred inside the
    ///   physical button window, whose cell sits off-centre. The mockup draws a plain square
    ///   with no such offset, so applying it here would double-count: the preview would show
    ///   everything shifted up and right from where it looks on the device.
    /// - **Rendered larger than the device's 60px cell.** Every dimension in the renderer is a
    ///   fraction of `size`, so a larger render is the identical layout at higher resolution —
    ///   nothing reflows, it is just not blocky on a Retina display.
    ///
    /// - Parameter pixelSize: Render resolution. Pass roughly twice the on-screen point size.
    public func previewImage(forButton index: Int, pixelSize: Int) -> NSImage? {
        guard let config = activePage?.buttons[index] else { return nil }
        guard let data = ImageRenderer.render(
            source: config.imageSource,
            title: config.title,
            size: pixelSize,
            statusColor: statusIndicatorColor(for: config.action),
            rotate: false,
            applyCenteringNudge: false
        ) else { return nil }
        return NSImage(data: data)
    }

    // MARK: - Copy & Paste

    /// Copies a button's whole configuration — image, action, title, long press.
    public func copyButton(at index: Int) {
        copiedButtonConfig = activePage?.buttons[index]
    }

    /// Pastes the copied configuration onto a button.
    public func pasteButton(to index: Int) {
        guard let config = copiedButtonConfig else { return }
        updateButtonConfig(at: index, config: config)
    }

    // MARK: - Idle Auto-Sleep

    /// Timestamp of the last physical interaction with the deck. Main thread only.
    private var lastInteraction = Date()
    private var idleTimer: Timer?

    /// How often to check for idleness. Coarse on purpose: the threshold is in minutes, so
    /// checking every 30 seconds is plenty and costs nothing.
    private static let idleCheckInterval: TimeInterval = 30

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

    private func checkIdle() {
        let minutes = SettingsStore.shared.idleSleepMinutes
        guard minutes > 0, isConnected, !isSleeping else { return }
        guard Date().timeIntervalSince(lastInteraction) >= Double(minutes) * 60 else { return }
        print("[DockController] Idle for \(minutes) min — sleeping the display")
        toggleSleep()
    }

    /// Records deck activity, and wakes the display if idle-sleep had turned it off.
    ///
    /// Called for every physical event, including releases and encoder detents, so that
    /// holding a key or spinning a knob counts as being in use.
    private func noteInteraction() {
        lastInteraction = Date()
        if isSleeping {
            // The press that wakes the deck should not also fire the key's action — you press
            // to wake, then press to act, which is how every backlit keyboard behaves.
            wakeAndRefresh()
        }
    }

    // MARK: - Folder Navigation

    /// Pages we navigated in from, innermost last. A folder "back" pops this rather than
    /// jumping to a fixed page index, so the same folder can be opened from several places
    /// and still return to whichever one you came from — and so nested folders work.
    private var folderStack: [Int] = []

    /// Whether the active page was reached through a folder button, i.e. there is somewhere
    /// to go back to. Drives the configurator's breadcrumb.
    @Published public var folderDepth: Int = 0

    /// Enters a folder page, remembering the page we came from.
    public func openFolder(pageIndex: Int) {
        guard let profile = activeProfile, profile.pages.indices.contains(pageIndex) else { return }
        // Re-entering the page you are already on would push a self-referential entry that
        // "back" could never meaningfully unwind.
        guard pageIndex != profile.currentPageIndex else { return }

        folderStack.append(profile.currentPageIndex)
        folderDepth = folderStack.count
        switchPage(to: pageIndex)
    }

    /// Returns to whichever page opened the current folder.
    ///
    /// Falls back to page 0 when the stack is empty — that happens when a back button is
    /// placed on a page that wasn't entered as a folder, and going somewhere sensible beats
    /// doing nothing on a key the user clearly expects to navigate.
    public func closeFolder() {
        let target = folderStack.popLast() ?? 0
        folderDepth = folderStack.count
        switchPage(to: target)
    }

    /// Clears folder navigation state. Called when the page context changes out from under
    /// the stack (profile switch, page deletion), where the remembered indices would either
    /// point at the wrong page or no longer exist.
    private func resetFolderStack() {
        folderStack.removeAll()
        folderDepth = 0
    }

    // MARK: - Profile & Page Navigation

    /// - Parameter automatically: True when the switch was triggered by the frontmost app
    ///   changing rather than by the user. Only a deliberate choice updates the profile the
    ///   deck returns to when an app-specific profile stops applying.
    public func switchProfile(to index: Int, automatically: Bool = false) {
        guard index >= 0, index < profiles.count else { return }
        if !automatically { baseProfileID = profiles[index].id }
        resetFolderStack()
        profileManager.switchProfile(to: index)

        self.activeProfileIndex = index
        self.activeProfile = self.profileManager.activeProfile
        self.activePage = self.profileManager.activePage

        renderCurrentPage()
    }

    public func switchPage(to index: Int) {
        guard var profile = activeProfile, index >= 0, index < profile.pages.count else { return }
        profile.currentPageIndex = index
        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to save profile")
        }

        self.activeProfile = profile
        self.activePage = profile.pages[index]
        if let pIndex = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[pIndex] = profile
        }

        renderCurrentPage()
    }

    // MARK: - Configuration Updates

    public func updateButtonConfig(at index: Int, config: ButtonConfig) {
        guard var profile = activeProfile, var page = activePage else { return }
        page.buttons[index] = config
        profile.pages[profile.currentPageIndex] = page

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to save profile")
        }

        self.activeProfile = profile
        self.activePage = page
        if let pIndex = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[pIndex] = profile
        }

        renderButton(at: index)
    }

    public func updateEncoderConfig(at index: Int, config: EncoderConfig) {
        guard var profile = activeProfile, var page = activePage else { return }
        page.encoders[index] = config
        profile.pages[profile.currentPageIndex] = page

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to save profile")
        }

        self.activeProfile = profile
        self.activePage = page
        if let pIndex = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[pIndex] = profile
        }
    }

    /// Appends a new empty page to the active profile and switches to it.
    ///
    /// Until this existed, multi-page support was unreachable dead code: the model, the page
    /// switcher, `switchPage`, and `Action.switchPage` all worked, but nothing could ever
    /// create a second page, so every profile had exactly one.
    public func addPage() {
        guard var profile = activeProfile else { return }
        profile.pages.append(Page(name: "Page \(profile.pages.count + 1)"))
        profile.currentPageIndex = profile.pages.count - 1
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to add page")
            return
        }

        self.activeProfile = profile
        self.activePage = profile.pages[profile.currentPageIndex]
        if let index = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[index] = profile
        }

        renderCurrentPage()
    }

    /// Creates a page intended to be used as a folder and returns its index.
    ///
    /// Pre-populates key 0 with a "Back" button. That button is an ordinary button the user
    /// can move, restyle, or delete — the alternative, silently reserving a key that doesn't
    /// appear in the configurator, would make the deck and the editor disagree about what is
    /// on the page.
    ///
    /// Unlike `addPage()` this does NOT switch to the new page: the caller is in the middle of
    /// configuring a button on the current page and shouldn't be yanked away from it.
    @discardableResult
    public func addFolderPage(named name: String? = nil) -> Int? {
        guard var profile = activeProfile else { return nil }

        var page = Page(name: name ?? "Folder \(profile.pages.count + 1)")
        page.buttons[0] = ButtonConfig(
            imageSource: .sfSymbol(name: "chevron.backward"),
            action: .folderBack,
            title: "Back"
        )
        profile.pages.append(page)
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to create folder page")
            return nil
        }

        self.activeProfile = profile
        if let index = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[index] = profile
        }
        return profile.pages.count - 1
    }

    /// Deletes a page from the active profile, keeping the current page index in range.
    ///
    /// Refuses to delete the last page: a profile with no pages has no `activePage`, which
    /// would leave the device blank with no way back through the UI.
    public func deletePage(at index: Int) {
        guard var profile = activeProfile,
              profile.pages.count > 1,
              profile.pages.indices.contains(index) else { return }

        profile.pages.remove(at: index)
        // Remembered page indices shift or dangle once a page is removed.
        resetFolderStack()
        // So do the page indices stored in actions. Without this, deleting page 2 of 3 left a
        // "go to page 3" key pointing past the end and a "go to page 2" key silently landing on
        // what used to be page 3.
        Self.remapPageReferences(in: &profile.pages, deleted: index)
        profile.currentPageIndex = min(profile.currentPageIndex, profile.pages.count - 1)
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to delete page")
            return
        }

        self.activeProfile = profile
        self.activePage = profile.pages[profile.currentPageIndex]
        if let pIndex = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[pIndex] = profile
        }

        renderCurrentPage()
    }

    // MARK: - Page references

    /// Shifts every page index stored in the pages' actions after `deleted` is removed: links
    /// past it move down one, links to it become no action. Returns how many were changed.
    @discardableResult
    static func remapPageReferences(in pages: inout [Page], deleted: Int) -> Int {
        var changed = 0
        func fix(_ action: Action) -> Action {
            switch action {
            case .switchPage(let i) where i == deleted: changed += 1; return .none
            case .switchPage(let i) where i > deleted: changed += 1; return .switchPage(pageIndex: i - 1)
            case .openFolder(let i) where i == deleted: changed += 1; return .none
            case .openFolder(let i) where i > deleted: changed += 1; return .openFolder(pageIndex: i - 1)
            case .multiAction(let actions, let delay): return .multiAction(actions: actions.map(fix), delayMs: delay)
            default: return action
            }
        }
        for p in pages.indices {
            for (key, var config) in pages[p].buttons {
                config.action = fix(config.action)
                config.longPressAction = config.longPressAction.map(fix)
                pages[p].buttons[key] = config
            }
            for (key, var enc) in pages[p].encoders {
                enc.clockwiseAction = fix(enc.clockwiseAction)
                enc.counterClockwiseAction = fix(enc.counterClockwiseAction)
                enc.pressAction = fix(enc.pressAction)
                pages[p].encoders[key] = enc
            }
        }
        let all = pages
        let dangling = all.flatMap { pageReferences(in: $0) }.filter { !all.indices.contains($0) }
        Evidence.emit("page.references-remapped", module: "Core.DockController", inv: "INV-PROF-PAGE-REFS-1",
                      req: "REQ-PROF-PAGE-REFS", exp: "EXP-PROF-PAGE-REFS", verdict: dangling.isEmpty ? .pass : .fail,
                      data: ["deleted": "\(deleted)", "remapped": "\(changed)", "dangling": "\(dangling.count)"],
                      human: "page links in actions follow the pages after a delete")
        return changed
    }

    /// Every page index a page's actions point at.
    static func pageReferences(in page: Page) -> [Int] {
        func refs(_ a: Action?) -> [Int] {
            switch a {
            case .switchPage(let i)?, .openFolder(let i)?: return [i]
            case .multiAction(let actions, _)?: return actions.flatMap { refs($0) }
            default: return []
            }
        }
        return page.buttons.values.flatMap { refs($0.action) + refs($0.longPressAction) }
            + page.encoders.values.flatMap { refs($0.clockwiseAction) + refs($0.counterClockwiseAction) + refs($0.pressAction) }
    }

    /// Blanks a single key on the device using the protocol's own clear command.
    ///
    /// Distinct from rendering a black image: `CLE` tells the firmware to drop that key's
    /// image outright, rather than covering it with black pixels.
    public func clearButton(at index: Int) {
        let connected = isConnected
        renderQueue.async { [weak self] in
            guard let self = self, connected else { return }
            do {
                try self.driver.clearButton(UInt8(index))
                try self.driver.flush()
            } catch {
                self.reportError(error, context: "Failed to clear button \(index)")
            }
        }
    }

    /// Clears the panel and puts the device to sleep. Called when the app quits so the deck
    /// isn't left displaying a stale page by a process that no longer exists.
    public func shutdownDevice() {
        guard isConnected else { return }
        widgetEngine.stopAll()
        gifAnimator.stopAll()
        // Synchronous on purpose: the process is about to exit, so this must complete before
        // `applicationWillTerminate` returns rather than being queued and lost.
        do {
            try driver.shutdown()
        } catch {
            print("[DockController] Shutdown command failed: \(error)")
        }
    }

    public func createProfile(name: String, appBundleID: String? = nil) {
        var newProfile = Profile(name: name)
        newProfile.appBundleIdentifier = appBundleID
        do {
            try profileManager.saveProfile(newProfile)
            try profileManager.loadProfiles()
        } catch {
            reportError(error, context: "Failed to create profile")
        }

        self.profiles = self.profileManager.profiles
        self.switchProfile(to: self.profiles.count - 1)
    }

    /// Writes the active profile to `url` as shareable JSON.
    public func exportActiveProfile(to url: URL) {
        guard let profile = activeProfile else { return }
        do {
            try profileManager.exportProfile(profile, to: url)
        } catch {
            reportError(error, context: "Failed to export profile")
        }
    }

    /// Writes the profile at `index` to `url` as shareable JSON.
    public func exportProfile(at index: Int, to url: URL) {
        guard profiles.indices.contains(index) else { return }
        do {
            try profileManager.exportProfile(profiles[index], to: url)
        } catch {
            reportError(error, context: "Failed to export profile")
        }
    }

    /// Ties the profile at `index` to an application, or unties it with nil.
    ///
    /// A profile tied to an app is switched to when that app comes to the front and away from
    /// when it leaves — see `profileSwitchTarget`.
    public func setAutoSwitchApp(_ bundleIdentifier: String?, forProfileAt index: Int) {
        guard profiles.indices.contains(index) else { return }
        var profile = profiles[index]
        let trimmed = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.appBundleIdentifier = (trimmed?.isEmpty ?? true) ? nil : trimmed
        profile.modifiedAt = Date()
        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to save profile")
            return
        }
        profiles[index] = profile
        if index == activeProfileIndex { activeProfile = profile }
    }

    /// Imports a profile from `url` and switches to it.
    public func importProfile(from url: URL) {
        do {
            try profileManager.importProfile(from: url)
            try profileManager.loadProfiles()
        } catch {
            reportError(error, context: "Failed to import profile")
            return
        }
        self.profiles = self.profileManager.profiles
        // Switch to the import so the user immediately sees what they just brought in.
        if let index = self.profiles.indices.last {
            self.switchProfile(to: index)
        }
    }

    public func deleteProfile(at index: Int) {
        do {
            try profileManager.deleteProfile(at: index)
        } catch {
            reportError(error, context: "Failed to delete profile")
        }
        self.profiles = self.profileManager.profiles
        self.switchProfile(to: max(0, index - 1))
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

    /// Main thread. True from the start of a wake until the deck is repainted.
    private var wakeInFlight = false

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
