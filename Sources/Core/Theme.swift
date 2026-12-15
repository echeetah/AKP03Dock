// <module id="Core.Theme" version="1.0.0" domain="DOM-RENDER" layer="LAY-MODEL">
//   <purpose>The deck palette and the icon dither styles.</purpose>
//   <context>Only the Industrial theme remains (DEC-ONE-THEME); the type stays so colours live in one place.</context>
//   <map>
//     <symbol name="DeckTheme">A colour scheme for what gets rendered **onto the device**</symbol>
//     <symbol name="DeckTheme.SegmentFill">What one segment of a segmented gauge should look like</symbol>
//     <symbol name="DeckTheme.segmentFill">The single rule for colouring a segmented gauge, shared by the device renderer and the</symbol>
//     <symbol name="DitherStyle">How icons (SF Symbols, app icons, images, GIF frames) are filtered onto the deck</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import AppKit

/// A colour scheme for what gets rendered **onto the device**.
///
/// Distinct from the configurator's own appearance, which follows the system light/dark
/// setting the way a Mac app should. This is the palette the key images and widgets are drawn
/// with, so it is the one the user actually looks at while using the deck. The two are
/// deliberately independent — a dark configurator with a bright deck is a perfectly reasonable
/// combination, and tying them together would force a choice nobody asked to make.
///
/// Every colour the renderer used to hardcode lives here. When adding a new widget or icon
/// style, take its colours from the theme rather than writing literals, or it will be the one
/// element that ignores the user's choice.
public struct DeckTheme: Sendable, Equatable {

    /// Stable identifier, persisted in settings. Renaming one orphans the user's selection,
    /// which falls back to the default.
    public let id: String
    public let name: String

    /// Backdrop behind SF Symbols, app icons, and unset keys.
    public let iconBackground: ColorRGB
    /// Backdrop behind live widgets. Usually slightly darker than `iconBackground`, which
    /// separates a data readout from a plain button at a glance.
    public let widgetBackground: ColorRGB
    /// Symbols, titles, and primary readouts.
    public let foreground: ColorRGB
    /// Headers and secondary text.
    public let secondaryForeground: ColorRGB
    /// The unfilled part of a gauge arc.
    public let gaugeTrack: ColorRGB

    /// What one segment of a segmented gauge should look like.
    public enum SegmentFill: Equatable { case off, normal, accent }

    /// Readings at or above this light the whole bar in the accent colour.
    public static let segmentCriticalPercentage = 80.0

    /// The single rule for colouring a segmented gauge, shared by the device renderer and the
    /// configurator's theme swatch so the two cannot disagree. The swatch used to hard-code an
    /// accent segment at 62%, which the renderer would never draw.
    ///
    /// A lit segment takes the accent when the whole reading is critical, or when the segment
    /// itself sits in the top quarter of the bar.
    public static func segmentFill(index: Int, count: Int, percentage: Double) -> SegmentFill {
        let normalized = max(0.0, min(1.0, percentage / 100.0))
        let active = Int((normalized * Double(count)).rounded())
        guard index < active else { return .off }
        let critical = percentage >= segmentCriticalPercentage
        let inTopQuarter = Double(index) / Double(count) >= 0.75
        return (critical || inTopQuarter) ? .accent : .normal
    }

    /// Per-widget accents. Kept explicit rather than derived from one hue so that a theme can
    /// keep CPU/RAM/disk visually distinguishable, which is most of the value of the gauges.
    public let cpuAccent: ColorRGB
    public let ramAccent: ColorRGB
    public let diskAccent: ColorRGB
    public let batteryAccent: ColorRGB
    public let downloadAccent: ColorRGB
    public let uploadAccent: ColorRGB
    public let clockAccent: ColorRGB

    public init(id: String, name: String,
                iconBackground: ColorRGB, widgetBackground: ColorRGB,
                foreground: ColorRGB, secondaryForeground: ColorRGB, gaugeTrack: ColorRGB,
                cpuAccent: ColorRGB, ramAccent: ColorRGB, diskAccent: ColorRGB,
                batteryAccent: ColorRGB, downloadAccent: ColorRGB, uploadAccent: ColorRGB,
                clockAccent: ColorRGB) {
        self.id = id
        self.name = name
        self.iconBackground = iconBackground
        self.widgetBackground = widgetBackground
        self.foreground = foreground
        self.secondaryForeground = secondaryForeground
        self.gaugeTrack = gaugeTrack
        self.cpuAccent = cpuAccent
        self.ramAccent = ramAccent
        self.diskAccent = diskAccent
        self.batteryAccent = batteryAccent
        self.downloadAccent = downloadAccent
        self.uploadAccent = uploadAccent
        self.clockAccent = clockAccent
    }
}

// MARK: - Built-in themes

public extension DeckTheme {

    /// Industrial Braun / Teenage Engineering theme:
    /// Deep instrument black (#0c0c0c / #141414), crisp cream/white (#ececec),
    /// subtle zinc (#8a8a8a), dark track (#282828), and iconic TE/Braun orange (#ff6a1a).
    static let industrialBraun = DeckTheme(
        id: "industrial_braun", name: "Industrial (Braun / TE)",
        iconBackground: ColorRGB(r: 20, g: 20, b: 20),
        widgetBackground: ColorRGB(r: 12, g: 12, b: 12),
        foreground: ColorRGB(r: 236, g: 236, b: 236),
        secondaryForeground: ColorRGB(r: 138, g: 138, b: 138),
        gaugeTrack: ColorRGB(r: 40, g: 40, b: 40),
        cpuAccent: ColorRGB(r: 255, g: 106, b: 26),
        ramAccent: ColorRGB(r: 255, g: 106, b: 26),
        diskAccent: ColorRGB(r: 255, g: 106, b: 26),
        batteryAccent: ColorRGB(r: 255, g: 106, b: 26),
        downloadAccent: ColorRGB(r: 255, g: 106, b: 26),
        uploadAccent: ColorRGB(r: 255, g: 106, b: 26),
        clockAccent: ColorRGB(r: 255, g: 106, b: 26)
    )

    /// The app has one look — the industrial panel — so the deck has one theme. The theme
    /// type stays so the renderer keeps its colours in one place rather than as literals.
    static let all: [DeckTheme] = [.industrialBraun]

    /// Looks up a theme by id, falling back to the industrial theme for an unknown one — which
    /// is what every older selection (Midnight, Nord, …) now resolves to.
    static func theme(withID id: String) -> DeckTheme {
        all.first { $0.id == id } ?? .industrialBraun
    }
}

// MARK: - Bridging

public extension ColorRGB {
    /// The `NSColor` for this value, in the device RGB space the renderer draws in.
    var nsColor: NSColor {
        NSColor(deviceRed: CGFloat(r) / 255.0,
                green: CGFloat(g) / 255.0,
                blue: CGFloat(b) / 255.0,
                alpha: 1.0)
    }
}

// MARK: - Icon dither

/// How icons (SF Symbols, app icons, images, GIF frames) are filtered onto the deck.
/// Chosen in Setup; see `docs/design/dither-probe-01.png` for the comparison it came from.
public enum DitherStyle: String, CaseIterable, Sendable {
    /// Ordered 8×8 Bayer; colourful parts of the icon light up in the accent. The default.
    case bayer8Accent
    /// Ordered 8×8 Bayer, ink only.
    case bayer8
    /// Ordered 4×4 Bayer with accent — a coarser, more visible dot pattern.
    case bayer4Accent
    /// The icon's own colours, unfiltered.
    case off

    public var displayName: String {
        switch self {
        case .bayer8Accent: return "Bayer 8 + Accent"
        case .bayer8: return "Bayer 8 Mono"
        case .bayer4Accent: return "Bayer 4 + Accent"
        case .off: return "Original"
        }
    }

    /// Side of the ordered matrix, or nil for no dither.
    var matrixSize: Int? {
        switch self {
        case .bayer8Accent, .bayer8: return 8
        case .bayer4Accent: return 4
        case .off: return nil
        }
    }

    var usesAccent: Bool { self == .bayer8Accent || self == .bayer4Accent }
}
