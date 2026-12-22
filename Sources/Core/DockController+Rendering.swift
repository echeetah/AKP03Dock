// <module id="Core.DockController.Rendering" version="1.0.0" domain="DOM-RENDER" layer="LAY-ENGINE">
//   <purpose>Everything drawn on the deck and in previews: render plans, page renders, press animation, knob level readouts, status dots, device re-initialisation.</purpose>
//   <context>Render work runs on renderQueue with state snapshotted on main; restores are cancelled when a key changes meanwhile. Split out of DockController.swift (an extension; stored state stays in the class).</context>
//   <map>
//     <symbol name="DockController.refreshNotificationWatch">Starts or stops notification polling to match what the current page actually shows</symbol>
//     <symbol name="DockController.ditherStyleDidChange">Repaints everything after the icon dither setting changes. GIF frames are keyed by the</symbol>
//     <symbol name="DockController.renderCurrentPage">Trigger re-rendering of all buttons for the current active page</symbol>
//     <symbol name="DockController.renderButton">Re-render a single button on the device</symbol>
//     <symbol name="DockController.previewImage">Renders exactly what would be pushed to a key, for the configurator's on-screen mockup</symbol>
//   </map>
//   <invariant id="INV-ACT-KNOB-LEVEL-1" checks="REQ-ACT-KNOB-LEVEL" accepts="EXP-ACT-KNOB-LEVEL" proof="knob.level" logs="evidence"/>
//   <invariant id="INV-LIFE-RESTORE-1" checks="REQ-LIFE-RESTORE" accepts="EXP-LIFE-RESTORE" proof="device.restored" logs="evidence"/>
//   <changes>[v1.0.0 — split from DockController 2026-12-15]</changes>
// </module>

import Foundation
import AppKit
import HID
import Combine

extension DockController {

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
    func renderPlan(for config: ButtonConfig) -> KeyRenderPlan {
        KeyRenderPlan(config: config,
                      statusColor: statusIndicatorColor(for: config.action),
                      size: imageSize,
                      rotate: detectedModel?.requiresImageRotation ?? false)
    }

    /// Snapshots plans for every display key on a page. **Must be called on the main thread.**
    func renderPlans(for page: Page) -> [Int: KeyRenderPlan] {
        var plans: [Int: KeyRenderPlan] = [:]
        for index in 0..<6 {
            plans[index] = renderPlan(for: displayedConfig(at: index, on: page))
        }
        return plans
    }

    // MARK: - Notification Watching

    /// How often to look for new notifications. Fast enough that a key reacting to a message
    /// still feels like a reaction; slow enough that walking the Dock's accessibility tree
    /// stays free. Nothing polls at all unless a key on the current page shows an app icon.
    static let notificationPollInterval: TimeInterval = 3.0



    /// Bundle identifiers shown as app icons on the current page — the only ones worth polling.
    var bundleIdentifiersOnPage: Set<String> {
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
    func pollNotifications() {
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
                Log.info("[DockController] \(bundleID) badge \(previous) -> \(current)")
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
    func playAttentionBounce(at index: Int, config: ButtonConfig) {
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
    static let pressAnimationScale: CGFloat = 0.82

    /// How long the shrunken frame stays up.
    ///
    /// The animation is deliberately a brief flash rather than something that tracks the hold:
    /// the device does report releases, so shrinking for the whole hold is possible, but it
    /// reads as the icon being stuck rather than as feedback. Tuned on hardware: 0.13s was too
    /// quick to register at a glance, 0.26s overshot. Applies uniformly to all six display
    /// keys — the three side buttons have no screen to animate.
    static let pressAnimationDuration: TimeInterval = 0.2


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
    func showPressedFrame(at index: Int, config: ButtonConfig) {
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
                Log.error("[DockController] Press animation failed on button \(index): \(error)")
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

    // MARK: - Knob level readout

    /// How long a knob's level stays on its key after the last turn.
    static let levelDisplayDuration: TimeInterval = 1.5

    /// The display key nearest each knob: the large knob sits beside the top-right key, the
    /// two small knobs below and beside the bottom-right one.
    static func levelKey(forEncoder encoder: Int) -> Int { encoder == 0 ? 2 : 5 }

    static func showsVolume(_ action: Action) -> Bool {
        if case .mediaControl(let m) = action { return m == .volumeUp || m == .volumeDown || m == .mute }
        return false
    }


    func isOverlaid(_ index: Int) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return (overlayUntil[index] ?? .distantPast) > Date()
    }

    /// Shows the system volume on the key nearest the knob, then puts the key back. Each turn
    /// restarts the timer, so the readout stays while the knob keeps moving.
    func showVolumeLevel(forEncoder encoder: Int) {
        guard isConnected, !isSleeping else { return }
        let key = Self.levelKey(forEncoder: encoder)
        let blank = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: .none, title: nil)
        let plan = renderPlan(for: activePage?.buttons[key] ?? blank)
        let rotate = detectedModel?.requiresImageRotation ?? false
        let size = imageSize
        // The media key is posted asynchronously; read the volume a moment later.
        renderQueue.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self = self else { return }
            // An output without a readable volume (many audio interfaces) still gets a readout,
            // saying so — silence looked like the knob had done nothing.
            let reading = SystemVolume.current()
            let fixed = reading == nil ? (SystemVolume.outputName() ?? "Output") : nil
            guard let frame = ImageRenderer.renderLevel(title: "VOL", percentage: (reading?.level ?? 0) * 100,
                                                        muted: reading?.muted ?? false, fixed: fixed,
                                                        size: size, rotate: rotate) else { return }
            self.stateLock.lock()
            self.overlayUntil[key] = Date().addingTimeInterval(Self.levelDisplayDuration)
            self.stateLock.unlock()
            self.cancelPendingKeyRestores(forButton: key)
            try? self.driver.setButtonImage(UInt8(key), jpegData: frame)
            try? self.driver.flush()
            Evidence.emit("knob.level", module: "Core.DockController", inv: "INV-ACT-KNOB-LEVEL-1",
                          req: "REQ-ACT-KNOB-LEVEL", exp: "EXP-ACT-KNOB-LEVEL", verdict: .pass,
                          data: ["encoder": "\(encoder)", "key": "\(key)",
                                 "level": reading.map { "\(Int($0.level * 100))" } ?? "fixed",
                                 "muted": "\(reading?.muted ?? false)"],
                          human: "volume shown on the key next to the knob")
            let restore = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock(); self.overlayUntil[key] = nil; self.stateLock.unlock()
                self.pushNormalFrame(at: key, plan: plan)
            }
            self.pendingKeyRestores[key] = restore
            self.renderQueue.asyncAfter(deadline: .now() + Self.levelDisplayDuration, execute: restore)
        }
    }

    /// Shows the knob's new mode ("MODE 2/3 · SCRL", name below) on the key nearest the knob,
    /// then puts the key back, like the volume readout.
    func showKnobMode(forEncoder encoder: Int, name: String, position: Int, of count: Int) {
        guard isConnected, !isSleeping else { return }
        let key = Self.levelKey(forEncoder: encoder)
        let blank = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: .none, title: nil)
        let plan = renderPlan(for: activePage.map { displayedConfig(at: key, on: $0) } ?? blank)
        let rotate = detectedModel?.requiresImageRotation ?? false
        let size = imageSize
        renderQueue.async { [weak self] in
            guard let self = self,
                  let frame = ImageRenderer.renderMode(name: name, position: position, of: count,
                                                       size: size, rotate: rotate) else { return }
            self.stateLock.lock()
            self.overlayUntil[key] = Date().addingTimeInterval(Self.levelDisplayDuration)
            self.stateLock.unlock()
            self.cancelPendingKeyRestores(forButton: key)
            try? self.driver.setButtonImage(UInt8(key), jpegData: frame)
            try? self.driver.flush()
            let restore = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock(); self.overlayUntil[key] = nil; self.stateLock.unlock()
                self.pushNormalFrame(at: key, plan: plan)
            }
            self.pendingKeyRestores[key] = restore
            self.renderQueue.asyncAfter(deadline: .now() + Self.levelDisplayDuration, execute: restore)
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
    func cancelPendingKeyRestores(forButton index: Int? = nil) {
        if let index = index {
            pendingKeyRestores[index]?.cancel()
            pendingKeyRestores[index] = nil
        } else {
            for (_, work) in pendingKeyRestores { work.cancel() }
            pendingKeyRestores.removeAll()
        }
    }

    /// Renders and pushes a key's unmodified image. Must be called on `renderQueue`.
    func pushNormalFrame(at index: Int, plan: KeyRenderPlan) {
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
    func reinitializeDeviceAndRender(brightness: Double, page: Page?, plans: [Int: KeyRenderPlan],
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
    func renderCurrentPageSync(page: Page, plans: [Int: KeyRenderPlan],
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
            // The plan was built on main with toggle state applied; read the image from it.
            let config = plans[index]?.config ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))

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
        let config = page.map { displayedConfig(at: index, on: $0) }
            ?? ButtonConfig(imageSource: .generated(color: .black, text: nil))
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

    func statusIndicatorColor(for action: Action) -> NSColor? {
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

        case .microphoneMute:
            // Live is the state to notice in a call; muted is red like OBS's mute.
            switch InputDevices.microphoneMuted() {
            case .some(false): return Self.indicatorActive
            case .some(true): return .systemRed
            case .none: return nil
            }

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
}
