// <module id="Core.Models" version="1.1.0" domain="DOM-PROFILES" layer="LAY-MODEL">
//   <purpose>Profile, page, button, encoder and action types and their JSON form.</purpose>
//   <context>Optional fields (long press) keep older profile files decoding.</context>
//   <map>
//     <symbol name="WidgetType">Dynamic widgets that update periodically on the button displays</symbol>
//     <symbol name="OBSAction">Actions for controlling OBS Studio via WebSocket v5</symbol>
//     <symbol name="Action">Represents an action that can be triggered by a button press or encoder event</symbol>
//     <symbol name="HotkeyAction">Keyboard shortcut definition</symbol>
//     <symbol name="MouseButton">Which physical mouse button a synthetic click emulates</symbol>
//     <symbol name="ScrollDirection">Direction of a synthetic scroll-wheel event</symbol>
//     <symbol name="MouseAction">A synthetic mouse event posted to the system event tap</symbol>
//     <symbol name="MouseActionFields">Flat, editor-friendly representation of a `MouseAction`</symbol>
//     <symbol name="MouseActionFields.Kind">Which variant of `MouseAction` is being edited</symbol>
//     <symbol name="MediaAction">Media playback actions</symbol>
//     <symbol name="ImageSource">Defines the source of a button's display image</symbol>
//     <symbol name="ColorRGB">Simple RGB color representation</symbol>
//     <symbol name="Profile">A profile contains pages of button/encoder configurations</symbol>
//     <symbol name="Profile.copyWithNewIdentity">Returns a copy carrying a fresh identity</symbol>
//     <symbol name="Page">A page within a profile contains button and encoder assignments</symbol>
//     <symbol name="ButtonConfig">Configuration for a single button</symbol>
//     <symbol name="KnobMode">one thing a knob does while turning; presets for the inspector</symbol>
//     <symbol name="EncoderConfig">Configuration for a rotary encoder</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — mapActions: one walk over every action of a key or knob]</changes>
// </module>

import Foundation

// MARK: - Widget Types

/// Dynamic widgets that update periodically on the button displays.
public enum WidgetType: String, Codable, Sendable, CaseIterable {
    /// Real-time CPU load percentage gauge
    case cpu = "CPU Usage"
    /// Real-time RAM memory usage gauge
    case ram = "RAM Usage"
    /// Live digital clock (HH:mm)
    case clock = "Digital Clock"
    /// Live upload/download network throughput
    case network = "Network Usage"
    /// Boot volume disk usage gauge
    case disk = "Disk Usage"
    /// Battery charge percentage (N/A on desktop Macs without a battery)
    case battery = "Battery"
    /// Currently playing track from Music.app or Spotify
    case nowPlaying = "Now Playing"
    /// System microphone: live or muted (pairs with the microphoneMute action)
    case microphone = "Microphone"
    /// Whether any app is using a camera right now
    case camera = "Camera"
}

// MARK: - OBS Studio Actions

/// Actions for controlling OBS Studio via WebSocket v5.
public enum OBSAction: Codable, Sendable {
    case toggleRecord
    case toggleStream
    case switchScene(sceneName: String)
    case toggleAudioMute(sourceName: String)
}

// MARK: - Action Types

/// Represents an action that can be triggered by a button press or encoder event.
public enum Action: Codable, Sendable {
    /// Send a keyboard shortcut (e.g., Cmd+C)
    case hotkey(HotkeyAction)
    /// Post a synthetic mouse event — scroll or click. Pairs naturally with the encoders:
    /// binding rotation to scroll up/down turns a knob into a scroll wheel.
    case mouse(MouseAction)
    /// Launch an application by bundle identifier
    case launchApp(bundleIdentifier: String)
    /// Open a URL in the default browser
    case openURL(url: String)
    /// Media playback control
    case mediaControl(MediaAction)
    /// Execute a shell command
    case shellCommand(command: String)
    /// Run a Shortcuts.app shortcut by name. A safer, more discoverable alternative to a raw
    /// shell command, and the macOS-native equivalent of a per-app plugin: muting Discord or
    /// controlling Zoom mostly already exist as published shortcuts.
    case runShortcut(name: String)
    /// Type a snippet into the front app, as if typed (any characters, emoji included)
    case typeText(text: String)
    /// OBS Studio WebSocket action
    case obs(OBSAction)
    /// Widget action (e.g. clicking widget toggles detail)
    case widget(WidgetType)
    /// Switch to a different profile
    case switchProfile(profileID: UUID)
    /// Switch to a different page within the current profile
    case switchPage(pageIndex: Int)
    /// Execute multiple actions in sequence
    case multiAction(actions: [Action], delayMs: Int)
    /// Enter a folder — switches to the given page and remembers where we came from, so a
    /// `folderBack` action returns there rather than to a fixed page index.
    case openFolder(pageIndex: Int)
    /// Leave the current folder, returning to whichever page opened it. Falls back to the
    /// first page if the navigation stack is empty (e.g. the user placed a back button on a
    /// page that isn't a folder).
    case folderBack
    /// Mute or unmute the system microphone — every app, with a readable state for the key
    case microphoneMute
    /// No action assigned
    case none

    /// Whether this action does nothing. Used to treat "a long-press action exists but is set
    /// to None" the same as having none at all — otherwise merely opening the long-press
    /// editor would silently defer the primary action to release.
    public var isNone: Bool {
        if case .none = self { return true }
        return false
    }
}

/// Keyboard shortcut definition.
public struct HotkeyAction: Codable, Sendable {
    public var keyCode: Int
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool
    
    public init(keyCode: Int, command: Bool = false, shift: Bool = false,
                option: Bool = false, control: Bool = false) {
        self.keyCode = keyCode
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }
}

// MARK: - Mouse Actions

/// Which physical mouse button a synthetic click emulates.
public enum MouseButton: String, Codable, Sendable, CaseIterable {
    case left
    case right
    /// The scroll-wheel button. Posted as `otherMouseDown/Up` with `CGMouseButton.center`,
    /// which is what apps listening for a middle click actually receive.
    case middle

    public var displayName: String {
        switch self {
        case .left: return "Left Click"
        case .right: return "Right Click"
        case .middle: return "Middle Click"
        }
    }
}

/// Direction of a synthetic scroll-wheel event.
///
/// Directions are named for the *gesture*, i.e. `.up` is what a physical wheel does when
/// pushed away from you. Whether the content moves up or down on screen depends on the
/// system's "Natural scrolling" setting, exactly as it would with a real wheel — the events
/// posted here are indistinguishable from hardware ones, so macOS applies that preference
/// downstream rather than us second-guessing it.
public enum ScrollDirection: String, Codable, Sendable, CaseIterable {
    case up
    case down
    case left
    case right

    public var displayName: String {
        switch self {
        case .up: return "Scroll Up"
        case .down: return "Scroll Down"
        case .left: return "Scroll Left"
        case .right: return "Scroll Right"
        }
    }
}

/// A synthetic mouse event posted to the system event tap.
///
/// Like `HotkeyAction`, these require Accessibility permission — macOS silently discards
/// synthetic input events from untrusted processes. `DockController` surfaces that as a real
/// error rather than letting the button appear to do nothing.
///
/// Clicks land wherever the pointer currently is; the dock never moves the cursor, because a
/// deck button press should not yank the pointer away from what the user is doing.
public enum MouseAction: Codable, Sendable {
    /// Scroll by `amount` wheel lines in `direction`. One line is roughly one notch of a
    /// physical wheel; macOS applies its own scroll acceleration on top.
    case scroll(direction: ScrollDirection, amount: Int)
    /// Click `button` at the current pointer location. `clickCount` 2 produces a genuine
    /// double-click (the click-state field is set, not two separate clicks).
    case click(button: MouseButton, clickCount: Int)
}

/// Flat, editor-friendly representation of a `MouseAction`.
///
/// The configurator edits actions as a set of independent fields (`@State` properties bound to
/// individual controls) rather than as one sum type, so that switching between Scroll and
/// Click preserves whatever the user had configured in the other mode instead of resetting it.
/// This struct is the bridge between that flat shape and the `MouseAction` stored in a profile.
///
/// It lives in `Core` rather than alongside the view so the model <-> fields round-trip can be
/// unit-tested without linking SwiftUI — `Core` is deliberately SwiftUI-free.
public struct MouseActionFields: Sendable {
    /// Which variant of `MouseAction` is being edited.
    public enum Kind: String, Sendable, CaseIterable {
        case scroll = "Scroll"
        case click = "Click"
    }

    public var kind: Kind = .scroll
    public var scrollDirection: ScrollDirection = .down
    public var scrollAmount: Int = 3
    public var clickButton: MouseButton = .left
    public var clickCount: Int = 1

    public init() {}

    /// Decompose a stored action into editable fields. Fields belonging to the *other* variant
    /// keep their defaults.
    public init(_ action: MouseAction) {
        switch action {
        case .scroll(let direction, let amount):
            kind = .scroll
            scrollDirection = direction
            scrollAmount = amount
        case .click(let button, let clicks):
            kind = .click
            clickButton = button
            clickCount = clicks
        }
    }

    /// Recompose the fields back into a storable action, using only the fields that belong to
    /// the currently selected `kind`.
    public var action: MouseAction {
        switch kind {
        case .scroll:
            return .scroll(direction: scrollDirection, amount: scrollAmount)
        case .click:
            return .click(button: clickButton, clickCount: clickCount)
        }
    }
}

/// Media playback actions.
public enum MediaAction: String, Codable, Sendable {
    case playPause
    case next
    case previous
    case volumeUp
    case volumeDown
    case mute
    /// Built-in display brightness (the keyboard's brightness keys; external displays ignore it)
    case brightnessUp
    case brightnessDown
}

// MARK: - Image Source

/// Defines the source of a button's display image.
public enum ImageSource: Codable, Sendable {
    /// Path to an image file (PNG / JPEG)
    case file(path: String)
    /// SF Symbol name (macOS 13+)
    case sfSymbol(name: String)
    /// Solid color with optional text overlay
    case generated(color: ColorRGB, text: String?)
    /// Animated GIF file path
    case animatedGIF(path: String)
    /// Dynamic live system widget
    case dynamicWidget(WidgetType)
    /// An installed app's own icon, resolved by bundle identifier at render time (so it
    /// stays current across app updates rather than freezing a snapshot).
    case appIcon(bundleIdentifier: String)
}

/// Simple RGB color representation.
public struct ColorRGB: Codable, Sendable, Equatable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
    
    public static let black = ColorRGB(r: 0, g: 0, b: 0)
    public static let white = ColorRGB(r: 255, g: 255, b: 255)
    public static let red = ColorRGB(r: 255, g: 59, b: 48)
    public static let green = ColorRGB(r: 52, g: 199, b: 89)
    public static let blue = ColorRGB(r: 0, g: 122, b: 255)
}

// MARK: - Profile Models

/// A profile contains pages of button/encoder configurations.
public struct Profile: Codable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var pages: [Page]
    public var currentPageIndex: Int
    /// Bundle identifier for auto-switching when this app becomes active
    public var appBundleIdentifier: String?
    public var createdAt: Date
    public var modifiedAt: Date
    
    public init(name: String, pages: [Page] = [Page()]) {
        self.id = UUID()
        self.name = name
        self.pages = pages
        self.currentPageIndex = 0
        self.appBundleIdentifier = nil
        self.createdAt = Date()
        self.modifiedAt = Date()
    }

    /// Returns a copy carrying a fresh identity.
    ///
    /// Used on import: a profile exported from this machine and imported back would otherwise
    /// share its `id` with the original and silently overwrite it, since profiles are stored
    /// in files named by UUID. The app association is dropped too — two profiles claiming the
    /// same bundle identifier would make auto-switching pick between them arbitrarily.
    public func copyWithNewIdentity(name: String) -> Profile {
        var copy = Profile(name: name, pages: pages)
        copy.currentPageIndex = min(currentPageIndex, max(0, pages.count - 1))
        copy.appBundleIdentifier = nil
        return copy
    }
}

/// A page within a profile contains button and encoder assignments.
///
/// NOTE: multi-page support exists in the model and in `DockController.switchPage`, but the
/// configurator currently has no "add page" control, so every profile has exactly one page
/// and `Action.switchPage` is effectively unreachable. See ROADMAP.md ("Folders").
public struct Page: Codable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    /// Button configurations keyed by button index.
    ///
    /// 0-5 are the LCD display buttons (these get a rendered image pushed to them); 6-8 are
    /// the three plain push-buttons below the grid, which have no screen and only carry an
    /// action. A missing key means "unconfigured" — the render loop substitutes a black cell.
    public var buttons: [Int: ButtonConfig]
    /// Encoder configurations keyed by encoder index (0-2)
    public var encoders: [Int: EncoderConfig]
    
    public init(name: String = "Page 1") {
        self.id = UUID()
        self.name = name
        self.buttons = [:]
        self.encoders = [:]
    }
}

/// Configuration for a single button.
public struct ButtonConfig: Codable, Sendable {
    public var imageSource: ImageSource
    public var action: Action
    public var title: String?

    /// Optional second action, run when the key is held past the long-press threshold.
    ///
    /// Setting this **changes when `action` fires**. With no long-press action the primary
    /// action runs the moment the key goes down, which feels immediate. Once a long-press
    /// action exists the two have to be told apart, so the primary action is deferred to
    /// release — there is no way to know a press is short until it ends. That trade-off is
    /// deliberate and per-button, so keys without a long press stay snappy.
    ///
    /// Optional in the JSON: profiles written before this existed decode with `nil`.
    public var longPressAction: Action?

    /// Optional action for two quick presses. Like a long press, binding it defers `action`:
    /// a single press runs only after the double-tap window closes. Optional in the JSON.
    public var doubleTapAction: Action?

    /// Makes the key a two-state toggle: presses alternate `action` and this one, and while
    /// the key is "on" (the last press ran this) it shows `toggleImageSource` if set.
    /// State lives in memory, starts "off" and resets when the page changes.
    public var toggleAction: Action?
    public var toggleImageSource: ImageSource?

    public init(imageSource: ImageSource = .generated(color: .black, text: nil),
                action: Action = .none,
                title: String? = nil,
                longPressAction: Action? = nil,
                doubleTapAction: Action? = nil,
                toggleAction: Action? = nil,
                toggleImageSource: ImageSource? = nil) {
        self.imageSource = imageSource
        self.action = action
        self.title = title
        self.longPressAction = longPressAction
        self.doubleTapAction = doubleTapAction
        self.toggleAction = toggleAction
        self.toggleImageSource = toggleImageSource
    }

    /// A long press or a double tap is bound, so the single press must wait to be told apart.
    public var defersPrimary: Bool {
        !(longPressAction?.isNone ?? true) || !(doubleTapAction?.isNone ?? true)
    }
}

extension ButtonConfig {
    /// Passes every action of the key through `transform`, with where it sits. The import
    /// warning and page-link remapping both use this: a new action field goes here, once.
    mutating func mapActions(_ transform: (Action, String) -> Action) {
        action = transform(action, "")
        longPressAction = longPressAction.map { transform($0, " (long press)") }
        doubleTapAction = doubleTapAction.map { transform($0, " (double tap)") }
        toggleAction = toggleAction.map { transform($0, " (toggle)") }
    }
}

/// Configuration for a rotary encoder.
public struct EncoderConfig: Codable, Sendable {
    /// Action when encoder is pressed
    public var pressAction: Action
    /// Action when encoder is rotated clockwise
    public var clockwiseAction: Action
    /// Action when encoder is rotated counter-clockwise
    public var counterClockwiseAction: Action
    
    /// Extra modes. When there are any, a press steps to the next mode instead of running
    /// `pressAction`, and turning runs the current mode's actions. Mode 1 is always this
    /// knob's own turn actions, called `name ?? "MAIN"`. Optional in the JSON.
    public var modes: [KnobMode]?
    public var name: String?

    public init(pressAction: Action = .none,
                clockwiseAction: Action = .none,
                counterClockwiseAction: Action = .none,
                modes: [KnobMode]? = nil,
                name: String? = nil) {
        self.pressAction = pressAction
        self.clockwiseAction = clockwiseAction
        self.counterClockwiseAction = counterClockwiseAction
        self.modes = modes
        self.name = name
    }

    /// Every mode, the knob's own actions first.
    public var allModes: [KnobMode] {
        [KnobMode(name: name ?? "MAIN", clockwise: clockwiseAction, counterClockwise: counterClockwiseAction)]
            + (modes ?? [])
    }

    public var hasModes: Bool { !(modes ?? []).isEmpty }
}

extension EncoderConfig {
    /// Every action of the knob, extra modes included. See `ButtonConfig.mapActions`.
    mutating func mapActions(_ transform: (Action, String) -> Action) {
        pressAction = transform(pressAction, " press")
        clockwiseAction = transform(clockwiseAction, " right")
        counterClockwiseAction = transform(counterClockwiseAction, " left")
        modes = modes?.map { mode in
            KnobMode(name: mode.name,
                     clockwise: transform(mode.clockwise, " right (mode \(mode.name))"),
                     counterClockwise: transform(mode.counterClockwise, " left (mode \(mode.name))"))
        }
    }
}

/// One thing a knob can do while turning: volume, scroll, zoom...
public struct KnobMode: Codable, Sendable {
    public var name: String
    public var clockwise: Action
    public var counterClockwise: Action

    public init(name: String, clockwise: Action, counterClockwise: Action) {
        self.name = name
        self.clockwise = clockwise
        self.counterClockwise = counterClockwise
    }

    /// Ready-made modes for the inspector.
    public static let presets: [KnobMode] = [
        KnobMode(name: "VOLUME", clockwise: .mediaControl(.volumeUp), counterClockwise: .mediaControl(.volumeDown)),
        KnobMode(name: "SCROLL", clockwise: .mouse(.scroll(direction: .up, amount: 3)),
                 counterClockwise: .mouse(.scroll(direction: .down, amount: 3))),
        KnobMode(name: "H-SCROLL", clockwise: .mouse(.scroll(direction: .right, amount: 3)),
                 counterClockwise: .mouse(.scroll(direction: .left, amount: 3))),
        KnobMode(name: "ZOOM", clockwise: .hotkey(HotkeyAction(keyCode: 0x18, command: true)),
                 counterClockwise: .hotkey(HotkeyAction(keyCode: 0x1B, command: true))),
        KnobMode(name: "TRACK", clockwise: .mediaControl(.next), counterClockwise: .mediaControl(.previous)),
        KnobMode(name: "BRIGHT", clockwise: .mediaControl(.brightnessUp), counterClockwise: .mediaControl(.brightnessDown)),
    ]
}
