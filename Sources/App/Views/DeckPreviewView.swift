// <module id="App.DeckPreviewView" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>The clickable mockup of the deck and the page strip; keys can be dragged onto each other or onto a page number to swap.</purpose>
//   <context>Key screens are drawn at 85 % of the keycap, as on the hardware.</context>
//   <map>
//     <symbol name="SelectedElement">public enum SelectedElement: Equatable {</symbol>
//     <symbol name="DeckPreviewView">public struct DeckPreviewView: View {</symbol>
//     <symbol name="ButtonPreviewCell">struct ButtonPreviewCell: View {</symbol>
//     <symbol name="SideButtonPreviewCell">One of the 3 physical push-buttons below the display grid. Unlike the 6 LCD buttons,</symbol>
//     <symbol name="EncoderPreviewCell">struct EncoderPreviewCell: View {</symbol>
//     <symbol name="DotScale">A ring of evenly spaced dots spanning 270°, open at the bottom — a printed dial scale</symbol>
//     <symbol name="KeyDragDrop">drag a key, drop another key on it to swap</symbol>
//     <symbol name="KeyDropTarget">drop a key on a page number to swap it with that page's key</symbol>
//     <symbol name="DeckFaceView">The device body with every control positioned from `DeckFaceLayout`</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — drag keys to swap them, drop on a page number]</changes>
// </module>

import SwiftUI
import Core
import HID
import AppKit
import UniformTypeIdentifiers

public enum SelectedElement: Equatable {
    case button(Int)
    case encoder(Int)
}


public struct DeckPreviewView: View {
    @ObservedObject var controller: DockController
    @Binding var selection: SelectedElement?

    /// Points per millimetre. The only scale decision in the mockup — every position and size
    /// comes from `DeckFaceLayout` in real millimetres and is multiplied by this.
    private let faceScale: CGFloat = 3.7
    
    public init(controller: DockController, selection: Binding<SelectedElement?>) {
        self.controller = controller
        self._selection = selection
    }
    

    public var body: some View {
        VStack(spacing: 20) {
            // Hardware mockup, laid out from the measured millimetre positions in
            // `DeckFaceLayout` and scaled by a single factor. Absolute placement rather than
            // stacks: the real device's controls do not line up on any grid a stack could
            // express — the small knobs share a baseline with the side buttons while the large
            // knob sits alone above them.
            DeckFaceView(controller: controller, selection: $selection, scale: faceScale)

            // Page switcher bar below the preview.
            //
            // Always shown (not just when there are 2+ pages, as it used to be) — otherwise
            // there is nowhere to put the "add page" button, which is exactly why multi-page
            // support sat unreachable: nothing could ever create the second page that would
            // have made the bar appear.
            if let profile = controller.activeProfile {
                HStack(spacing: 8) {
                    // Breadcrumb: shows that the deck is currently inside a folder, and offers
                    // the way out. Without it, a folder page is indistinguishable from any
                    // other page in the configurator.
                    if controller.folderDepth > 0 {
                        Button(action: { controller.closeFolder() }) {
                            Label("Back", systemImage: "chevron.backward")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .help("Leave this folder")

                        Text(String(repeating: "▸ ", count: controller.folderDepth))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Text("PAGE")
                        .font(AppFonts.label(9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(IndustrialUI.dim)
                    
                    ForEach(0..<profile.pages.count, id: \.self) { pageIdx in
                        Button(action: {
                            controller.switchPage(to: pageIdx)
                        }) {
                            let current = profile.currentPageIndex == pageIdx
                            Text(String(format: "%02d", pageIdx + 1))
                                .font(AppFonts.dot(13))
                                .frame(width: 34, height: 24)
                                .background(RoundedRectangle(cornerRadius: 4)
                                    .fill(current ? IndustrialUI.orange.opacity(0.08) : IndustrialUI.panelHi))
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(current ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1))
                                .foregroundColor(current ? IndustrialUI.orange : IndustrialUI.dim)
                        }
                        .buttonStyle(.plain)
                        // Right-click to delete. Deliberately not a visible button: pages are
                        // deleted rarely and irreversibly, so it shouldn't sit one stray click
                        // away from the switcher you use constantly.
                        .contextMenu {
                            if profile.pages.count > 1 {
                                Button("Delete Page \(pageIdx + 1)", role: .destructive) {
                                    controller.deletePage(at: pageIdx)
                                }
                            }
                        }
                        // Drop a key on a page number: it trades places with the key in the
                        // same position on that page.
                        .keyDropTarget(controller: controller, page: pageIdx)
                    }

                    Button(action: {
                        controller.addPage()
                    }) {
                        Text("+")
                            .font(AppFonts.label(12, weight: .bold))
                            .foregroundColor(IndustrialUI.dim)
                            .frame(width: 24, height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(IndustrialUI.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Add a page")
                }
            }
        }
    }
}

// MARK: - Industrial Mockup Style
//
// The mockup is drawn flat, the way an instrument's front panel is printed: no drop shadows,
// no gradients, no simulated chrome. That is a deliberate design call (see the design-taste
// notes the redesign followed — "no shadows on the knob", "flat minimal controls"), and it is
// also why the earlier device *photograph* was dropped: the photo's controls sit where the real
// unit's do, which is not where `DeckFaceLayout` puts them after the symmetry corrections, so
// every key and knob was drawn twice, slightly apart.
//
// Selection is a thin orange outline rather than a glow, for the same reason.

/// Stroke width for the selection outline, in points.
private let selectionStroke: CGFloat = 2

// MARK: - Button Preview Cell

struct ButtonPreviewCell: View {
    @ObservedObject var controller: DockController
    let index: Int
    let isSelected: Bool
    /// Edge length in points; the hardware key is square (see `DeckFaceLayout.keySide`).
    var side: CGFloat = 66
    let action: () -> Void

    private var corner: CGFloat { side * 0.14 }

    /// Lit screen area as a fraction of the keycap, as seen on the hardware.
    static let screenScale: CGFloat = 0.85

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.black)

                // The actual device image, rendered by the same code that feeds the hardware.
                // Drawn at 85% of the key: on the real deck the lit screen sits inside the
                // keycap with a dark margin, so a full-bleed preview looked larger than the
                // hardware. Only the preview changes; the device image is untouched.
                KeyPreviewImage(controller: controller, index: index,
                                side: side * Self.screenScale)
                    .clipShape(RoundedRectangle(cornerRadius: corner * Self.screenScale, style: .continuous))

                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(isSelected ? IndustrialUI.orange : IndustrialUI.lineHi,
                                  lineWidth: isSelected ? selectionStroke : 1)
            }
            .frame(width: side, height: side)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Side Button Preview Cell

/// One of the 3 physical push-buttons below the display grid. Unlike the 6 LCD buttons,
/// side buttons have no screen — there's nothing to show but whether a trigger action is
/// assigned.
struct SideButtonPreviewCell: View {
    let index: Int
    let config: ButtonConfig?
    let isSelected: Bool
    /// Diameter in points. Round on the hardware.
    var diameter: CGFloat = 54
    let action: () -> Void

    private var hasAction: Bool {
        guard let action = config?.action else { return false }
        if case .none = action { return false }
        return true
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                // Flat key cap with a printed ring, in the OP-1 manner: the cap is a plain disc
                // and the ring is what tells you it is a key.
                Circle().fill(IndustrialUI.panelHi)
                Circle()
                    .strokeBorder(isSelected ? IndustrialUI.orange : IndustrialUI.lineHi,
                                  lineWidth: isSelected ? selectionStroke : 1)

                // These keys have no screen, so the only thing to show is whether anything is
                // bound to them.
                Circle()
                    .fill(hasAction ? IndustrialUI.orange : IndustrialUI.faint)
                    .frame(width: diameter * 0.14, height: diameter * 0.14)
            }
            .frame(width: diameter, height: diameter)
        }
        .buttonStyle(.plain)
        .help(hasAction ? "SW-0\(index - 5)" : "SW-0\(index - 5) — no action")
    }
}

// MARK: - Encoder Preview Cell

struct EncoderPreviewCell: View {
    let index: Int
    let config: EncoderConfig?
    let isSelected: Bool
    /// Diameter in points. Encoder 0 is the large knob — nearly twice a key's width on the
    /// real device (see `DeckFaceLayout`).
    var diameter: CGFloat = 48
    let action: () -> Void

    private var hasBinding: Bool {
        guard let config = config else { return false }
        return !(config.pressAction.isNone && config.clockwiseAction.isNone
                 && config.counterClockwiseAction.isNone)
    }

    /// Dots around the dial scale. More on the large knob so their spacing reads the same.
    private var scaleDots: Int { index == 0 ? 27 : 15 }

    var body: some View {
        Button(action: action) {
            ZStack {
                // Collar: a flat ring carrying a printed dot scale from 7 to 5 o'clock, like the
                // dial of an instrument knob (design reference K09b-3). Everything stays inside
                // the knob's own diameter, so the drawing never changes its footprint.
                Circle().fill(IndustrialUI.panel)
                Circle().strokeBorder(IndustrialUI.line, lineWidth: 1)

                DotScale(count: scaleDots, color: IndustrialUI.dim)
                    .frame(width: diameter * 0.86, height: diameter * 0.86)

                // Cap: a plain flat disc, no shading.
                Circle()
                    .fill(IndustrialUI.panelHi)
                    .overlay(Circle().strokeBorder(IndustrialUI.lineHi, lineWidth: 1))
                    .frame(width: diameter * 0.66, height: diameter * 0.66)

                // Position marker: a short line toward 12 o'clock. Orange when the knob is bound
                // to something, otherwise just printed.
                Capsule()
                    .fill(hasBinding ? IndustrialUI.orange : IndustrialUI.dim)
                    .frame(width: max(2, diameter * 0.05), height: diameter * 0.16)
                    .offset(y: -diameter * 0.21)

                if isSelected {
                    Circle().strokeBorder(IndustrialUI.orange, lineWidth: selectionStroke)
                }
            }
            .frame(width: diameter, height: diameter)
        }
        .buttonStyle(.plain)
        .help("ENC-0\(index + 1)" + (index == 0 ? " · large knob" : " · small knob"))
    }
}

/// A ring of evenly spaced dots spanning 270°, open at the bottom — a printed dial scale.
private struct DotScale: View {
    let count: Int
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2
            let dot = max(1.4, radius * 0.06)
            ForEach(0..<count, id: \.self) { i in
                // From 135° (7 o'clock) clockwise through 12 to 405° (5 o'clock). SwiftUI's y
                // axis points down, so 90° is the bottom of the circle.
                let angle = (135.0 + 270.0 * Double(i) / Double(count - 1)) * .pi / 180
                Circle()
                    .fill(color)
                    .frame(width: dot, height: dot)
                    .position(x: radius + (radius - dot) * CGFloat(cos(angle)),
                              y: radius + (radius - dot) * CGFloat(sin(angle)))
            }
        }
    }
}

// MARK: - Hardware Face

/// The device body with every control positioned from `DeckFaceLayout`.
///
/// Everything is expressed in millimetres and multiplied by `scale`, so the mockup can be
/// resized by changing one number and stays proportionally faithful to the hardware.
///
/// Absolute placement rather than nested stacks: the real device's controls do not line up on
/// any grid a stack could express — the small knobs share a baseline with the side buttons
/// while the large knob sits alone above them, and the key grid's columns are on a different
/// pitch from the side buttons' columns.
///
/// **Layout is owned entirely by `DeckFaceLayout`.** This view decides how things look, never
/// where they are; the position checks in `testFaceLayoutIsPhysicallyCoherent` are what keep the
/// symmetry the face was tuned to.
struct DeckFaceView: View {
    @ObservedObject var controller: DockController
    @Binding var selection: SelectedElement?
    let scale: CGFloat


    private func pt(_ mm: CGFloat) -> CGFloat { mm * scale }
    private func pt(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale) }

    /// Gap between a printed tag and the edge of the control it names, in millimetres.
    private let tagGap: CGFloat = 1.7

    /// Line the bottom-row tags share: just above the small knobs, which are the taller of the
    /// bottom-row controls. Tags go *above* the row, never below it — the bottom margin was
    /// tuned to mirror the top one, and printing under the row would undo that.
    private var bottomRowTagY: CGFloat {
        DeckFaceLayout.bottomRowY - DeckFaceLayout.smallKnobDiameter / 2 - tagGap
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            shell

            // Key tags sit in the gaps of the grid, left-aligned to each key.
            ForEach(0..<6, id: \.self) { index in
                let center = DeckFaceLayout.keyCenter(index)
                tag(String(format: "%02d", index + 1))
                    .frame(width: pt(DeckFaceLayout.keySide), alignment: .leading)
                    .position(x: pt(center.x),
                              y: pt(center.y - DeckFaceLayout.keySide / 2 - tagGap))
            }

            ForEach(0..<3, id: \.self) { offset in
                tag("SW-0\(offset + 1)")
                    .position(x: pt(DeckFaceLayout.sideButtonCenter(offset).x), y: pt(bottomRowTagY))
            }

            // The large knob's tag rides the same line as the top-row key tags.
            tag("ENC-01")
                .position(x: pt(DeckFaceLayout.largeKnobCenter.x),
                          y: pt(DeckFaceLayout.keyCenter(0).y - DeckFaceLayout.keySide / 2 - tagGap))
            ForEach(1..<3, id: \.self) { index in
                tag("ENC-0\(index + 1)")
                    .position(x: pt(DeckFaceLayout.knobCenter(index).x), y: pt(bottomRowTagY))
            }

            ForEach(0..<6, id: \.self) { index in
                ButtonPreviewCell(
                    controller: controller,
                    index: index,
                    isSelected: selection == .button(index),
                    side: pt(DeckFaceLayout.keySide)
                ) {
                    selection = .button(index)
                }
                // Before .position: after it the view spans the whole face, and so would the drop zone.
                .keyDragDrop(key: index, controller: controller) { selection = .button(index) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Key \(index + 1)")
                .accessibilityValue(controller.activePage?.buttons[index]?.accessibilitySummary ?? "Empty")
                .accessibilityAddTraits(selection == .button(index) ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection = .button(index) }
                .position(pt(DeckFaceLayout.keyCenter(index)))
                .contextMenu { buttonClipboardMenu(for: index) }
            }

            ForEach(0..<3, id: \.self) { offset in
                SideButtonPreviewCell(
                    index: 6 + offset,
                    config: controller.activePage?.buttons[6 + offset],
                    isSelected: selection == .button(6 + offset),
                    diameter: pt(DeckFaceLayout.sideButtonDiameter)
                ) {
                    selection = .button(6 + offset)
                }
                .keyDragDrop(key: 6 + offset, controller: controller, round: true) { selection = .button(6 + offset) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Button \(offset + 1) below the keys")
                .accessibilityValue(controller.activePage?.buttons[6 + offset]?.accessibilitySummary ?? "Empty")
                .accessibilityAddTraits(selection == .button(6 + offset) ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection = .button(6 + offset) }
                .position(pt(DeckFaceLayout.sideButtonCenter(offset)))
                .contextMenu { buttonClipboardMenu(for: 6 + offset) }
            }

            ForEach(0..<3, id: \.self) { index in
                EncoderPreviewCell(
                    index: index,
                    config: controller.activePage?.encoders[index],
                    isSelected: selection == .encoder(index),
                    diameter: pt(DeckFaceLayout.knobDiameter(index))
                ) {
                    selection = .encoder(index)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(index == 0 ? "Large knob" : "Knob \(index + 1)")
                .accessibilityValue(controller.activePage?.encoders[index].map {
                    "left: \($0.counterClockwiseAction.summary); right: \($0.clockwiseAction.summary)"
                        + ($0.hasModes ? "; press: next mode" : "; press: \($0.pressAction.summary)")
                } ?? "Empty")
                .accessibilityAddTraits(selection == .encoder(index) ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection = .encoder(index) }
                .position(pt(DeckFaceLayout.knobCenter(index)))
            }
        }
        .frame(width: pt(DeckFaceLayout.faceWidth), height: pt(DeckFaceLayout.faceHeight))
    }

    /// A printed part marking: small, monospaced, capitalised, dim.
    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: max(6, pt(1.75)), weight: .semibold, design: .monospaced))
            .tracking(0.6)
            .foregroundColor(IndustrialUI.dim)
            .fixedSize()
    }

    /// The body shell: a flat instrument panel with a quiet dot grid, no shading.
    private var shell: some View {
        let shape = RoundedRectangle(cornerRadius: pt(DeckFaceLayout.faceCornerRadius), style: .continuous)
        return ZStack {
            shape.fill(IndustrialUI.panel)

            // Dot grid on a 5mm pitch — the "quiet" background texture from the design notes.
            // Drawn on a Canvas so it is one pass rather than hundreds of views.
            Canvas { context, size in
                let pitch = pt(5)
                let dot = max(0.8, pt(0.22))
                var y = pitch
                while y < size.height {
                    var x = pitch
                    while x < size.width {
                        context.fill(Path(ellipseIn: CGRect(x: x - dot / 2, y: y - dot / 2,
                                                            width: dot, height: dot)),
                                     with: .color(IndustrialUI.faint))
                        x += pitch
                    }
                    y += pitch
                }
            }
            .clipShape(shape)

            shape.strokeBorder(IndustrialUI.lineHi, lineWidth: 1)
        }
        .frame(width: pt(DeckFaceLayout.faceWidth), height: pt(DeckFaceLayout.faceHeight))
    }

    /// Copy/paste menu shared by the display and side button cells.
    ///
    /// The clipboard lives on the controller, not in a view: the inspector is destroyed and
    /// recreated whenever the selection changes, so view-local state would be lost between
    /// copying one button and pasting onto another.
    @ViewBuilder
    private func buttonClipboardMenu(for index: Int) -> some View {
        Button("Copy Button") { controller.copyButton(at: index) }
            .disabled(controller.activePage?.buttons[index] == nil)

        Button("Paste Button") { controller.pasteButton(to: index) }
            .disabled(controller.copiedButtonConfig == nil)
    }
}

// MARK: - Drag and drop

/// What a dragged key carries: its slot on the current page.
private let keyDragPrefix = "akp03.key:"

private func draggedKey(from providers: [NSItemProvider], _ done: @escaping (Int) -> Void) -> Bool {
    guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
        guard let text = object as? String, text.hasPrefix(keyDragPrefix),
              let key = Int(text.dropFirst(keyDragPrefix.count)) else { return }
        DispatchQueue.main.async { done(key) }
    }
    return true
}

private struct KeyDragDrop: ViewModifier {
    let key: Int
    @ObservedObject var controller: DockController
    var round = false
    let onMoved: () -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrag { NSItemProvider(object: "\(keyDragPrefix)\(key)" as NSString) }
            .onDrop(of: [.plainText, .fileURL], isTargeted: $targeted) { providers in
                // An image file from Finder becomes the key's icon; another key swaps places.
                if let file = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) {
                    _ = file.loadObject(ofClass: URL.self) { url, _ in
                        guard let url = url else { return }
                        DispatchQueue.main.async {
                            if controller.setKeyImage(at: key, fileURL: url) { onMoved() }
                        }
                    }
                    return true
                }
                return draggedKey(from: providers) { source in
                    if controller.moveKey(source, to: key) { onMoved() }
                }
            }
            .overlay {
                // The drop target is outlined the way a selection is, dashed while it is only a target.
                if targeted {
                    let stroke = StrokeStyle(lineWidth: 2, dash: [4, 3])
                    if round { Circle().stroke(IndustrialUI.orange, style: stroke) }
                    else { RoundedRectangle(cornerRadius: 8).stroke(IndustrialUI.orange, style: stroke) }
                }
            }
    }
}

private struct KeyDropTarget: ViewModifier {
    @ObservedObject var controller: DockController
    let page: Int
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.plainText], isTargeted: $targeted) { providers in
                draggedKey(from: providers) { source in
                    controller.moveKey(source, to: source, onPage: page)
                }
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 4).stroke(IndustrialUI.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                }
            }
    }
}

extension View {
    /// Drag this key and drop other keys on it to swap them, or drop an image file to use it.
    func keyDragDrop(key: Int, controller: DockController, round: Bool = false, onMoved: @escaping () -> Void) -> some View {
        modifier(KeyDragDrop(key: key, controller: controller, round: round, onMoved: onMoved))
    }
    /// Drop a key here to swap it with the same key on `page`.
    func keyDropTarget(controller: DockController, page: Int) -> some View {
        modifier(KeyDropTarget(controller: controller, page: page))
    }
}
