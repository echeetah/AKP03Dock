// <module id="Core.DockController" version="1.5.0" domain="DOM-LIFECYCLE" layer="LAY-ENGINE">
//   <purpose>Central controller: device lifecycle, active profile and page, input handling with long press, rendering to the device, idle sleep, auto-switching by frontmost app.</purpose>
//   <context>@Published state is main-thread only; render work snapshots it before hopping to renderQueue. A long press defers the primary action to release.</context>
//   <map>
//     <symbol name="DockController">Central controller coordinating HID hardware, active profiles, actions, widgets, OBS, and animations</symbol>
//     <symbol name="DockController.setAllowUntestedDevices">turns untested N3-family models on or off and restarts the driver</symbol>
//     <symbol name="DockController.start">Initialize and start the Dock controller. Safe to call more than once — subsequent</symbol>
//   </map>
//   <invariant id="INV-LIFE-SLEEP-1" checks="REQ-LIFE-SLEEP" accepts="EXP-LIFE-SLEEP" proof="device.slept" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — key.trigger evidence for long press] [v1.2.0 — the release of a waking press is swallowed; sleep evidence] [v1.3.0 — one restore per wake] [v1.4.0 — moveKey, undo, knob volume readout] [v1.5.0 — split into +Input, +Rendering, +Profiles, +Lifecycle]</changes>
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
    /// Undo steps available for the active profile (⌘Z in the configurator).
    @Published public var undoCount: Int = 0
    @Published public var profiles: [Profile] = []
    @Published public var activeProfileIndex: Int = 0
    @Published public var activeProfile: Profile? = nil {
        didSet { if oldValue?.id != activeProfile?.id { refreshUndoCount() } }
    }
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

    var cancellables = Set<AnyCancellable>()
    var renderQueue = DispatchQueue(label: "com.akp03dock.renderQueue", qos: .userInteractive)

    /// Lock-protected mirror of `isConnected`/`isSleeping`, safe to read from background
    /// queues (e.g. WidgetEngine/GIFAnimator frame callbacks) that must not touch `@Published`
    /// state directly, since those are only safe to read/write on the main thread.
    let stateLock = NSLock()
    var connectedMirror: Bool = false
    var sleepingMirror: Bool = false

    /// Guards against `start()` running twice. The app starts the controller at launch, but
    /// older code also started it when the configurator window appeared; a second run would
    /// re-register every device/status callback and re-subscribe to OBS.
    var hasStarted = false

    /// Shared instance. The controller owns the HID connection, so there must only ever be
    /// one — and the app delegate needs to reach it at launch, before any SwiftUI view exists.
    public static let shared = DockController()

    /// - Parameter profileManager: tests pass one on a temporary folder.
    public init(profileManager: ProfileManager = ProfileManager()) {
        self.driver = AKP03HIDDriver()
        self.profileManager = profileManager
        self.obsClient = OBSClient()
        self.actionExecutor = ActionExecutor(obsClient: obsClient)
        self.statusMonitor = StatusMonitor()
        self.widgetEngine = WidgetEngine()
        self.gifAnimator = GIFAnimator()
        profileManager.onUndoChanged = { [weak self] in
            if Thread.isMainThread { self?.refreshUndoCount() }
            else { DispatchQueue.main.async { self?.refreshUndoCount() } }
        }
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
            Log.error("[DockController] Failed to load profiles: \(error)")
        }

        // 2. Check Permissions
        self.isAccessibilityGranted = StatusMonitor.isAccessibilityTrusted
        // Logged explicitly because the failure mode is so misleading: when a TCC grant goes
        // stale (see scripts/build_app_bundle.sh — ad-hoc signatures pin the cdhash, which
        // changes on every rebuild), System Settings still shows the app as allowed while
        // every synthetic keystroke and scroll is silently dropped. This line is the fastest
        // way to tell "permission actually missing" apart from "action wired up wrong".
        Log.info("[DockController] Accessibility trusted: \(self.isAccessibilityGranted)")
        if !self.isAccessibilityGranted {
            // Ask at launch rather than waiting for the user to open the configurator and
            // notice the banner. This app is headless — at login it shows no window at all,
            // so a permission that is only requested from a window is a permission that may
            // never get requested. macOS shows this prompt at most once per app.
            StatusMonitor.requestAccessibilityPermissions()
        }

        // Scripts drive the deck over a private local socket (akp03-cli press/set-text/...).
        let server = ControlServer { [weak self] line in
            self?.handleControlCommand(line) ?? "error app is shutting down"
        }
        do { try server.start(); controlServer = server }
        catch { Log.error("[DockController] Control socket failed to start: \(error)") }

        // 3. Setup Action Executor callbacks
        actionExecutor.onActionFailed = { [weak self] message in self?.lastError = message }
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
                Log.info("[DockController] Auto-switching to \(self.profiles[target].name) for \(bundleID)")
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
            Log.info("[DockController] System sleeping: turning off display")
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
            Log.info("[DockController] System woke: restoring display")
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
            guard let self = self, self.safeIsConnected, !self.safeIsSleeping,
                  !self.isOverlaid(buttonIndex) else { return }
            do {
                try self.driver.setButtonImage(UInt8(buttonIndex), jpegData: jpegData)
                try self.driver.flush()
            } catch {
                self.reportError(error, context: "Failed to update widget on button \(buttonIndex)")
            }
        }

        gifAnimator.onFrameReady = { [weak self] buttonIndex, jpegData in
            guard let self = self, self.safeIsConnected, !self.safeIsSleeping,
                  !self.isOverlaid(buttonIndex) else { return }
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
            Log.info("[DockController] Device connected: \(model)")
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

        // Opt-in update check, at most once a day (off unless switched on in Setup).
        UpdateChecker.shared.checkIfDue()

        // 9. Start HID Driver
        driver.allowUntestedDevices = SettingsStore.shared.allowUntestedDevices
        driver.start()
    }

    /// Turns matching of untested N3-family devices on or off; restarts the driver so the
    /// USB matching follows. Main thread.
    public func setAllowUntestedDevices(_ allow: Bool) {
        SettingsStore.shared.allowUntestedDevices = allow
        guard hasStarted else { return }
        // stop() does not report a disconnect; clear the deck state ourselves so nothing
        // talks to the closed handle until the driver finds the deck again.
        if isConnected { deviceDidDisconnect() }
        driver.stop()
        driver.allowUntestedDevices = allow
        driver.start()
    }

    /// Key image size for the connected model, falling back to the AKP03/AKP03E size when no
    /// device is attached. Previously the render path hardcoded `ImageRenderer.defaultSize`,
    /// so `DeviceModel.buttonImageResolution` existed but was never consulted — meaning any
    /// model with a different cell size (the AKP03R Rev 2 uses 64) would have rendered wrong.
    /// NOTE: reads `@Published detectedModel`, so it is only safe on the main thread. Every
    /// background render path snapshots it into a local alongside `rotate` before hopping to
    /// `renderQueue` — see the threading rules in ARCHITECTURE.md.
    var imageSize: Int {
        detectedModel?.buttonImageResolution ?? ImageRenderer.defaultSize
    }

    /// Converts a brightness percentage to the protocol's `UInt8`.
    ///
    /// `UInt8(someDouble)` *traps* (hard crash, not a throw) for anything outside 0...255 or
    /// for NaN, and this value ultimately comes from user defaults and a SwiftUI slider
    /// binding, so it is clamped here rather than trusted.
    static func clampBrightness(_ value: Double) -> UInt8 {
        guard value.isFinite else { return 80 }
        return UInt8(max(0.0, min(100.0, value)))
    }

    // MARK: - Error Reporting

    /// Log an error and surface it via `lastError` for simple UI display.
    /// Safe to call from any thread.
    func reportError(_ error: Error, context: String) {
        let message = "\(context): \(error.localizedDescription)"
        Log.info("[DockController] \(message)")
        DispatchQueue.main.async { [weak self] in
            self?.lastError = message
        }
    }

    // MARK: - Thread-safe connection/sleep mirror

    /// Must be called on the main thread (mirrors the `@Published` write).
    func setConnected(_ value: Bool) {
        stateLock.lock()
        connectedMirror = value
        stateLock.unlock()
    }

    /// Must be called on the main thread; also updates the `@Published isSleeping` property.
    func setSleeping(_ value: Bool) {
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

    var safeIsConnected: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return connectedMirror
    }

    var safeIsSleeping: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return sleepingMirror
    }


    // MARK: - Stored state used by the extensions (extensions cannot hold stored properties)

    /// Armed long-press timers, keyed by button index. Main thread only.
    var longPressTimers: [Int: DispatchWorkItem] = [:]

    /// Buttons whose long-press action already fired during the current hold, so the
    /// subsequent release doesn't also fire the short action.
    var longPressFired: Set<Int> = []
    /// Single presses waiting for the double-tap window to close, by button. Main thread.
    var pendingSingleTaps: [Int: DispatchWorkItem] = [:]
    /// Buttons whose current press was the second of a double tap: their release runs nothing.
    var doubleTapFired: Set<Int> = []
    /// Toggle keys that are on, as "pageID#index". Main thread; kept while the app runs.
    var toggledOn: Set<String> = []
    /// Current mode of each knob that has modes, as "pageID#encN" → index. Main thread.
    var knobModes: [String: Int] = [:]
    /// Images that scripts put on keys over the control socket, by key. Main thread; never saved.
    var scriptOverrides: [Int: ImageSource] = [:]
    /// The control socket; started with the controller.
    var controlServer: ControlServer?

    /// Runs an action, first warning if it needs Accessibility permission we don't have.
    /// Keys whose press woke the deck; their release is swallowed too.
    var wakePresses: Set<Int> = []

    /// Badge counts as of the last poll, keyed by bundle identifier. Used to tell a *new*
    /// notification from one that was already there.
    var lastKnownBadges: [String: Int] = [:]

    /// Suppresses the animation on the first poll after the watched set changes. Seeing five
    /// unread messages for the first time is not five messages arriving.
    var hasBadgeBaseline = false

    var notificationTimer: Timer?

    /// The set currently being polled, so an unchanged page can be recognised and left alone.
    var watchedBundleIdentifiers: Set<String> = []

    /// Pending deferred redraws of a key, by button index — the press animation's restore and
    /// the frames of a notification bounce both live here, so either cancels the other. Only touched on `renderQueue`,
    /// which is serial, so no extra locking is needed.
    var pendingKeyRestores: [Int: DispatchWorkItem] = [:]

    /// Keys showing a level readout, until when. Read from the widget and GIF queues.
    var overlayUntil: [Int: Date] = [:]

    /// The profile the deck returns to when an app-specific one stops applying. Set by any
    /// switch the user makes deliberately; automatic switches leave it alone.
    var baseProfileID: UUID?

    /// Pages we navigated in from, innermost last. A folder "back" pops this rather than
    /// jumping to a fixed page index, so the same folder can be opened from several places
    /// and still return to whichever one you came from — and so nested folders work.
    var folderStack: [Int] = []

    /// Whether the active page was reached through a folder button, i.e. there is somewhere
    /// to go back to. Drives the configurator's breadcrumb.
    @Published public var folderDepth: Int = 0

    /// Timestamp of the last physical interaction with the deck. Main thread only.
    var lastInteraction = Date()

    var idleTimer: Timer?

    /// Main thread. True from the start of a wake until the deck is repainted.
    var wakeInFlight = false

}
