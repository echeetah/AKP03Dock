// <module id="App.MenuBarIcon" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Template image for the menu bar: the deck face in outline.</purpose>
//   <map>
//     <symbol name="MenuBarIcon">The menu bar glyph: the deck's face in outline — six keys and the big knob — matching the</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import AppKit

/// The menu bar glyph: the deck's face in outline — six keys and the big knob — matching the
/// app icon instead of a stock SF Symbol grid.
///
/// A template image, so macOS tints it for light/dark menu bars and highlights it when open;
/// the accent colour is left to the app icon, since a coloured menu bar item would be the one
/// thing on the bar ignoring the system's own styling.
enum MenuBarIcon {
    static let image: NSImage = {
        let size = NSSize(width: 22, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.set()

            // Face outline.
            let face = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.5, width: 20, height: 13),
                                    xRadius: 2.5, yRadius: 2.5)
            face.lineWidth = 1.2
            face.stroke()

            // 2×3 keys.
            for row in 0..<2 {
                for col in 0..<3 {
                    NSBezierPath(roundedRect: NSRect(x: 3.5 + CGFloat(col) * 3.6,
                                                     y: 8.6 - CGFloat(row) * 3.6,
                                                     width: 2.6, height: 2.6),
                                 xRadius: 0.5, yRadius: 0.5).fill()
                }
            }

            // Knob with its indicator cut out.
            let knob = NSBezierPath(ovalIn: NSRect(x: 14, y: 5, width: 5.4, height: 5.4))
            knob.lineWidth = 1.2
            knob.stroke()
            NSBezierPath(rect: NSRect(x: 16.2, y: 8.1, width: 1, height: 2)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "AKP03 Dock"
        return image
    }()
}
