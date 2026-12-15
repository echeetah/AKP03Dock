// <module id="App.IndustrialUIComponents" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Design tokens and controls of the industrial panel style: key grids, fields, flags, dot level, sheets.</purpose>
//   <map>
//     <symbol name="IndustrialUI">Shared industrial Braun / Teenage Engineering / Eurorack design tokens for AKP03Dock</symbol>
//     <symbol name="HexScrewView">A micro hex screw for module chassis corners</symbol>
//     <symbol name="ChassisCard">Eurorack / PCB chassis container with corner hex screws and technical title bar</symbol>
//     <symbol name="SolderPadView">PCB circular solder pad with trace line connecting to an event label</symbol>
//     <symbol name="SegmentGrid">A grid of flat option keys, replacing a pop-up menu</symbol>
//     <symbol name="StatusFlag">One entry in a terminal-style status line</symbol>
//     <symbol name="StatusFlagsView">Device state as terminal flags — `[■] HID  [□] OBS` — rather than coloured status capsules</symbol>
//     <symbol name="DotLevelView">A level control drawn as a row of dots: click a dot to set the level to it</symbol>
//     <symbol name="FormLabel">Small capitals above a field: `TITLE OVERLAY`, `KEYBOARD SHORTCUT`</symbol>
//     <symbol name="FormField">A labelled form row: label above, control below</symbol>
//     <symbol name="FormNote">Explanatory text under a control. Running text, so the mono face at body case, not caps</symbol>
//     <symbol name="IndustrialFieldStyle">Dark well with a hairline border that turns orange while editing</symbol>
//     <symbol name="IndustrialButtonStyle">Flat secondary key for commands like BROWSE or NEW FOLDER PAGE</symbol>
//     <symbol name="KeyToggleStyle">A toggle drawn as a latching key — modifier keys read as keys, not checkboxes</symbol>
//     <symbol name="StepperKeys">`−  012  +` stepper with a dot-matrix readout</symbol>
//     <symbol name="MediaActionGrid">The six media commands as keys. One definition so the button, encoder and step editors</symbol>
//     <symbol name="MicroText">Probe 03 `.micro`: tiny, widely tracked capitals for section and chassis markings</symbol>
//     <symbol name="RackBay">Probe 03 `.deck-rack` / `.inspector-rack`: a window-coloured bay with a hairline border</symbol>
//     <symbol name="IndustrialPrimaryButtonStyle">Primary command key: solid ink, as the selected button on probe 03's theme switch</symbol>
//     <symbol name="SheetChrome">Frame for every sheet: micro marking and dot-matrix title over a hairline, the content on</symbol>
//     <symbol name="PanelPopover">Contents of a small popover panel: micro marking, dot-matrix title, then a column of keys</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — dark/light/system palettes; fixed screen colours]</changes>
// </module>

import SwiftUI
import Core

/// Shared industrial Braun / Teenage Engineering / Eurorack design tokens for AKP03Dock.
public enum IndustrialUI {

    /// The configurator's look. The deck itself is unaffected: key screens stay black.
    public enum Appearance: String, CaseIterable {
        case dark, light, system
        public var label: String { rawValue.capitalized }
    }

    public static let appearanceKey = "com.akp03dock.settings.appearance"

    public static var appearance: Appearance {
        get { UserDefaults.standard.string(forKey: appearanceKey).flatMap(Appearance.init) ?? .dark }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: appearanceKey) }
    }

    /// Whether the light palette is in use now (System follows macOS).
    public static var isLight: Bool {
        switch appearance {
        case .dark: return false
        case .light: return true
        case .system: return NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        }
    }

    public static var colorScheme: ColorScheme { isLight ? .light : .dark }

    private static func pick(_ dark: (Double, Double, Double), _ light: (Double, Double, Double)) -> Color {
        let c = isLight ? light : dark
        return Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    // Dark: the TE/Braun instrument panel. Light: probe 03's paper panel (#e9e8e4 …).
    public static var bg: Color { pick((12, 12, 12), (233, 232, 228)) }
    public static var win: Color { pick((18, 18, 18), (246, 245, 242)) }
    public static var panel: Color { pick((23, 23, 23), (236, 234, 228)) }
    public static var panelHi: Color { pick((32, 32, 32), (252, 251, 249)) }
    public static var ink: Color { pick((236, 236, 236), (18, 18, 18)) }
    public static var dim: Color { pick((138, 138, 138), (118, 115, 109)) }
    public static var faint: Color { pick((44, 44, 44), (216, 213, 204)) }
    public static var line: Color { pick((38, 38, 38), (220, 217, 210)) }
    public static var lineHi: Color { pick((58, 58, 58), (197, 193, 182)) }
    public static var orange: Color { pick((255, 106, 26), (255, 90, 0)) }
    public static var orangeGlow: Color { orange.opacity(isLight ? 0.14 : 0.22) }
    public static var solderGold: Color { pick((212, 145, 70), (184, 108, 48)) }
    public static var screw: Color { pick((56, 56, 56), (181, 176, 164)) }
    /// Text field well, a step off the panel it sits on (probe 03 `.form-input`).
    public static var field: Color { pick((14, 14, 14), (255, 255, 255)) }
    /// Selected key fill (probe 03 `.mode-btn.active`).
    public static var activeFill: Color { pick((31, 22, 16), (255, 236, 224)) }
    public static var orangeDim: Color { pick((138, 56, 9), (255, 210, 184)) }
    /// A key screen: black in both looks, as on the hardware — and so is what is drawn on it.
    public static let screen = Color.black
    public static let screenInk = Color(red: 236 / 255, green: 236 / 255, blue: 236 / 255)
    public static let screenDim = Color(red: 138 / 255, green: 138 / 255, blue: 138 / 255)
    public static let screenFaint = Color(red: 60 / 255, green: 60 / 255, blue: 60 / 255)
    public static let screenAccent = Color(red: 255 / 255, green: 106 / 255, blue: 26 / 255)
}

/// A micro hex screw for module chassis corners.
public struct HexScrewView: View {
    public var size: CGFloat = 6.0
    public init(size: CGFloat = 6.0) { self.size = size }

    public var body: some View {
        ZStack {
            Circle()
                .fill(IndustrialUI.screw)
                .frame(width: size, height: size)
                .overlay(
                    Circle().stroke(Color.black.opacity(0.8), lineWidth: 0.8)
                )
            Rectangle()
                .fill(Color.black.opacity(0.7))
                .frame(width: size * 0.7, height: 1.0)
        }
    }
}

/// Eurorack / PCB chassis container with corner hex screws and technical title bar.
public struct ChassisCard<Content: View>: View {
    let title: String?
    let subtitle: String?
    let content: Content

    public init(title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(IndustrialUI.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(IndustrialUI.line, lineWidth: 1)
                )

            // Screws at 4 corners
            HexScrewView(size: 6).padding([.top, .leading], 6)
            HStack { Spacer(); HexScrewView(size: 6).padding([.top, .trailing], 6) }
            VStack { Spacer(); HexScrewView(size: 6).padding([.bottom, .leading], 6) }
            VStack { Spacer(); HStack { Spacer(); HexScrewView(size: 6).padding([.bottom, .trailing], 6) } }

            VStack(alignment: .leading, spacing: 12) {
                if let title = title {
                    HStack(alignment: .center) {
                        Text(title.uppercased())
                            .font(AppFonts.label(10.5, weight: .bold))
                            .foregroundColor(IndustrialUI.ink)
                            .tracking(1.0)

                        if let subtitle = subtitle {
                            Spacer()
                            Text(subtitle.uppercased())
                                .font(AppFonts.label(8.5, weight: .semibold))
                                .foregroundColor(IndustrialUI.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 3)
                                        .stroke(IndustrialUI.orange.opacity(0.4), lineWidth: 1)
                                        .background(IndustrialUI.orange.opacity(0.08))
                                )
                        }
                    }
                    .padding(.bottom, 6)
                    .overlay(
                        Rectangle()
                            .fill(IndustrialUI.line)
                            .frame(height: 1),
                        alignment: .bottom
                    )
                }

                content
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }
}

/// PCB circular solder pad with trace line connecting to an event label.
public struct SolderPadView: View {
    let label: String
    let code: String
    let isConnected: Bool

    public init(label: String, code: String, isConnected: Bool = true) {
        self.label = label
        self.code = code
        self.isConnected = isConnected
    }

    public var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(isConnected ? IndustrialUI.solderGold : Color(white: 0.22))
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle().stroke(Color.black.opacity(0.8), lineWidth: 1.5)
                    )
                Circle()
                    .fill(Color.black)
                    .frame(width: 4, height: 4)
            }

            Text(label.uppercased())
                .font(AppFonts.label(9.5, weight: .bold))
                .foregroundColor(IndustrialUI.ink)

            Spacer()

            Text(code)
                .font(AppFonts.label(8, weight: .medium))
                .foregroundColor(IndustrialUI.dim)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(IndustrialUI.faint)
                .cornerRadius(2)
        }
    }
}

// MARK: - Segment grid

/// A grid of flat option keys, replacing a pop-up menu.
///
/// Every option stays visible: the design notes this redesign follows treat controls hidden
/// behind a menu as an anti-pattern ("nothing hidden"), and a choice between a handful of
/// actions or icon styles is exactly where a menu hides too much. Selection is an orange
/// outline and label, matching the selection language on the device mockup.
public struct SegmentGrid<Option: Hashable>: View {
    let options: [Option]
    let label: (Option) -> String
    let columns: Int
    @Binding var selection: Option
    let onChange: (() -> Void)?

    public init(_ options: [Option], selection: Binding<Option>, columns: Int = 4,
                label: @escaping (Option) -> String, onChange: (() -> Void)? = nil) {
        self.options = options
        self._selection = selection
        self.columns = columns
        self.label = label
        self.onChange = onChange
    }

    public var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    guard option != selection else { return }
                    selection = option
                    onChange?()
                } label: {
                    VStack(spacing: 4) {
                        // The key's LED, as on probe 03's mode keys.
                        Circle()
                            .fill(selected ? IndustrialUI.orange : IndustrialUI.dim.opacity(0.6))
                            .frame(width: 4, height: 4)
                        Text(label(option).uppercased())
                            .font(AppFonts.label(9, weight: .bold))
                            .tracking(0.5)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                        .foregroundColor(selected ? IndustrialUI.orange : IndustrialUI.dim)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selected ? IndustrialUI.activeFill : IndustrialUI.panelHi)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(selected ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Status flags

/// One entry in a terminal-style status line.
public struct StatusFlag: Identifiable {
    public let id: String
    public let isOn: Bool
    public init(_ label: String, on: Bool) { id = label; isOn = on }
}

/// Device state as terminal flags — `[■] HID  [□] OBS` — rather than coloured status capsules.
///
/// Capsules with a dot before the word read as a stock UI pattern; flags in square brackets are
/// how a firmware console or a `ls`-style listing reports state, which fits an app that is in
/// the end a front panel for a USB device. Every flag must reflect real state.
public struct StatusFlagsView: View {
    let flags: [StatusFlag]
    let trailing: [String]
    /// Drawn on a black screen (the menu bar display): fixed screen colours in both looks.
    let onScreen: Bool

    public init(flags: [StatusFlag], trailing: [String] = [], onScreen: Bool = false) {
        self.flags = flags
        self.trailing = trailing
        self.onScreen = onScreen
    }

    private var ink: Color { onScreen ? IndustrialUI.screenInk : IndustrialUI.ink }
    private var dim: Color { onScreen ? IndustrialUI.screenDim : IndustrialUI.dim }
    private var faint: Color { onScreen ? IndustrialUI.screenFaint : IndustrialUI.faint }

    public var body: some View {
        HStack(spacing: 14) {
            ForEach(flags) { flag in
                HStack(spacing: 5) {
                    Text(flag.isOn ? "[■]" : "[□]")
                        .foregroundColor(flag.isOn ? ink : faint)
                    Text(flag.id)
                        .foregroundColor(flag.isOn ? ink : dim)
                }
            }
            ForEach(trailing, id: \.self) { field in
                Text(field).foregroundColor(dim)
            }
        }
        .font(AppFonts.label(9.5, weight: .semibold))
        .tracking(0.5)
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Dot level

/// A level control drawn as a row of dots: click a dot to set the level to it.
///
/// Stands in for a horizontal slider, which the design probes rejected, and reads like the
/// segment display on an instrument. Each dot is one tenth.
public struct DotLevelView: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let dots: Int
    let onCommit: () -> Void

    public init(value: Binding<Double>, range: ClosedRange<Double> = 0...100, dots: Int = 10,
                onCommit: @escaping () -> Void) {
        self._value = value
        self.range = range
        self.dots = dots
        self.onCommit = onCommit
    }

    private func level(at index: Int) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * Double(index + 1) / Double(dots)
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<dots, id: \.self) { i in
                let lit = value >= level(at: i) - 0.0001
                Circle()
                    .fill(lit ? IndustrialUI.ink : IndustrialUI.faint)
                    .frame(width: 7, height: 7)
                    .padding(2)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Clicking the lowest lit dot again turns the level off entirely —
                        // otherwise zero would be unreachable.
                        let target = level(at: i)
                        value = (i == 0 && value <= target + 0.0001 && value > range.lowerBound)
                            ? range.lowerBound : target
                        onCommit()
                    }
            }
            Text(String(format: "%03d", Int(value.rounded())))
                .font(AppFonts.dot(13))
                .foregroundColor(IndustrialUI.ink)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: - Form controls (probe 03 `.form-*`)

/// Small capitals above a field: `TITLE OVERLAY`, `KEYBOARD SHORTCUT`.
public struct FormLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text.uppercased())
            .font(AppFonts.label(9, weight: .bold))
            .tracking(0.5)
            .foregroundColor(IndustrialUI.dim)
    }
}

/// A labelled form row: label above, control below.
public struct FormField<Content: View>: View {
    let label: String
    let content: Content
    public init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FormLabel(label)
            content
        }
    }
}

/// Explanatory text under a control. Running text, so the mono face at body case, not caps.
public struct FormNote: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(AppFonts.mono(9.5))
            .foregroundColor(IndustrialUI.dim)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Dark well with a hairline border that turns orange while editing.
public struct IndustrialFieldStyle: TextFieldStyle {
    @FocusState private var focused: Bool
    public init() {}
    public func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .focused($focused)
            .font(AppFonts.mono(11))
            .foregroundColor(IndustrialUI.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.field))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(focused ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1))
    }
}

public extension TextFieldStyle where Self == IndustrialFieldStyle {
    static var industrial: IndustrialFieldStyle { IndustrialFieldStyle() }
}

/// Flat secondary key for commands like BROWSE or NEW FOLDER PAGE.
public struct IndustrialButtonStyle: ButtonStyle {
    var destructive = false
    public init(destructive: Bool = false) { self.destructive = destructive }
    public func makeBody(configuration: Configuration) -> some View {
        let tint = destructive ? Color(red: 1, green: 0.23, blue: 0.19) : IndustrialUI.ink
        return configuration.label
            .font(AppFonts.label(9.5, weight: .bold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundColor(tint.opacity(configuration.isPressed ? 0.6 : 1))
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isPressed ? IndustrialUI.faint : IndustrialUI.panelHi))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(destructive ? tint.opacity(0.4) : IndustrialUI.line, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

public extension ButtonStyle where Self == IndustrialButtonStyle {
    static var industrial: IndustrialButtonStyle { IndustrialButtonStyle() }
    static var industrialDestructive: IndustrialButtonStyle { IndustrialButtonStyle(destructive: true) }
}

/// A toggle drawn as a latching key — modifier keys read as keys, not checkboxes.
public struct KeyToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            VStack(spacing: 4) {
                Circle().fill(on ? IndustrialUI.orange : IndustrialUI.dim.opacity(0.6)).frame(width: 4, height: 4)
                configuration.label
                    .font(AppFonts.label(9, weight: .bold))
                    .textCase(.uppercase)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundColor(on ? IndustrialUI.orange : IndustrialUI.dim)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 4).fill(on ? IndustrialUI.activeFill : IndustrialUI.panelHi))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

public extension ToggleStyle where Self == KeyToggleStyle {
    static var key: KeyToggleStyle { KeyToggleStyle() }
}

/// `−  012  +` stepper with a dot-matrix readout.
public struct StepperKeys: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    public init(value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) {
        self._value = value
        self.range = range
        self.step = step
    }
    public var body: some View {
        HStack(spacing: 6) {
            Button("−") { value = max(range.lowerBound, value - step) }
                .buttonStyle(.industrial)
                .disabled(value <= range.lowerBound)
            Text(String(format: "%03d", value))
                .font(AppFonts.dot(15))
                .foregroundColor(IndustrialUI.ink)
                .frame(minWidth: 40)
            Button("+") { value = min(range.upperBound, value + step) }
                .buttonStyle(.industrial)
                .disabled(value >= range.upperBound)
        }
    }
}

/// Defaults for a whole industrial panel: type, colour, tint and button look, so controls
/// that are not individually styled still read as part of the same instrument.
public extension View {
    func industrialPanelDefaults() -> some View {
        self
            .font(AppFonts.mono(11))
            .foregroundColor(IndustrialUI.ink)
            .tint(IndustrialUI.orange)
            .buttonStyle(.industrial)
            .textFieldStyle(.industrial)
    }
}

/// The six media commands as keys. One definition so the button, encoder and step editors
/// list them in the same order.
public struct MediaActionGrid: View {
    @Binding var selection: MediaAction
    public init(selection: Binding<MediaAction>) { self._selection = selection }
    static let options: [(MediaAction, String)] = [
        (.playPause, "Play/Pause"), (.previous, "Prev"), (.next, "Next"),
        (.volumeDown, "Vol −"), (.volumeUp, "Vol +"), (.mute, "Mute"),
    ]
    public var body: some View {
        SegmentGrid(Self.options.map(\.0), selection: $selection, columns: 3) { action in
            Self.options.first { $0.0 == action }?.1 ?? ""
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Probe 03 `.micro`: tiny, widely tracked capitals for section and chassis markings.
public struct MicroText: View {
    let text: String
    let color: Color
    public init(_ text: String, color: Color = IndustrialUI.dim) { self.text = text; self.color = color }
    public var body: some View {
        Text(text.uppercased())
            .font(AppFonts.label(8.5, weight: .medium))
            .tracking(1.4)
            .foregroundColor(color)
            .lineLimit(1)
    }
}

/// Probe 03 `.deck-rack` / `.inspector-rack`: a window-coloured bay with a hairline border
/// and a screw in each corner.
public struct RackBay<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        content
            .background(IndustrialUI.win)
            .overlay(Rectangle().strokeBorder(IndustrialUI.line, lineWidth: 1))
            .overlay(alignment: .topLeading) { HexScrewView().padding(7) }
            .overlay(alignment: .topTrailing) { HexScrewView().padding(7) }
            .overlay(alignment: .bottomLeading) { HexScrewView().padding(7) }
            .overlay(alignment: .bottomTrailing) { HexScrewView().padding(7) }
    }
}

/// Primary command key: solid ink, as the selected button on probe 03's theme switch.
public struct IndustrialPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFonts.label(9.5, weight: .bold))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundColor(IndustrialUI.bg)
            .padding(.horizontal, 12)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(IndustrialUI.ink.opacity(!isEnabled ? 0.3 : configuration.isPressed ? 0.7 : 1)))
            .contentShape(Rectangle())
    }
}

public extension ButtonStyle where Self == IndustrialPrimaryButtonStyle {
    static var industrialPrimary: IndustrialPrimaryButtonStyle { IndustrialPrimaryButtonStyle() }
}

/// Frame for every sheet: micro marking and dot-matrix title over a hairline, the content on
/// the window colour, dark regardless of system appearance — the same top bar as the window.
public struct SheetChrome<Trailing: View, Content: View>: View {
    let micro: String
    let title: String
    let trailing: Trailing
    let content: Content
    public init(micro: String, title: String,
                @ViewBuilder trailing: () -> Trailing,
                @ViewBuilder content: () -> Content) {
        self.micro = micro
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    MicroText(micro)
                    Text(title.uppercased())
                        .font(AppFonts.dot(20, weight: .black))
                        .tracking(1.4)
                        .foregroundColor(IndustrialUI.ink)
                }
                Spacer()
                trailing
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .overlay(Rectangle().fill(IndustrialUI.line).frame(height: 1), alignment: .bottom)

            content
        }
        .background(IndustrialUI.win)
        .industrialPanelDefaults()
        .preferredColorScheme(IndustrialUI.colorScheme)
    }
}

/// Contents of a small popover panel: micro marking, dot-matrix title, then a column of keys.
/// Used where a system menu would otherwise appear, so menus match the rest of the panel.
public struct PanelPopover<Content: View>: View {
    let micro: String
    let title: String
    let content: Content
    public init(micro: String, title: String, @ViewBuilder content: () -> Content) {
        self.micro = micro
        self.title = title
        self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                MicroText(micro)
                Text(title.uppercased())
                    .font(AppFonts.dot(16, weight: .black))
                    .tracking(1.2)
                    .foregroundColor(IndustrialUI.ink)
                    .lineLimit(1)
            }
            .padding(.bottom, 4)
            content
        }
        .padding(14)
        .frame(width: 240, alignment: .leading)
        .background(IndustrialUI.win)
        .industrialPanelDefaults()
        .preferredColorScheme(IndustrialUI.colorScheme)
    }
}
