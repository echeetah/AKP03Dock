// <module id="Core.ImageRenderer" version="1.1.0" domain="DOM-RENDER" layer="LAY-ENGINE">
//   <purpose>Renders a key's image source (symbol, app icon, file, GIF, colour, widget) into the device's JPEG, with dither, badge, status dot and press animation.</purpose>
//   <context>Draws into its own CGBitmapContext so it is safe off the main thread. The centering nudge applies only to images bound for the device.</context>
//   <map>
//     <symbol name="ImageRenderer">Renders dynamic images, SF Symbols, files, widgets, and text overlays into JPEG buffers for the AKP03 display buttons</symbol>
//     <symbol name="ImageRenderer.centeringNudge">public static func centeringNudge(for size: Int) -&gt; CGFloat {</symbol>
//     <symbol name="ImageRenderer.render">Render an `ImageSource` into JPEG data suitable for the specified device button</symbol>
//     <symbol name="ImageRenderer.dithered">The same filter for an image that did not come through `render` (GIF frames)</symbol>
//     <symbol name="ImageRenderer.drawWidget">public static func drawWidget(_ type: WidgetType, in rect: CGRect, size: Int) {</symbol>
//     <symbol name="ImageRenderer.renderMode">a knob mode readout while switching modes</symbol>
//     <symbol name="ImageRenderer.renderLevel">a transient level readout for a turning knob</symbol>
//   </map>
//   <invariant id="INV-RENDER-CELL-1" checks="REQ-RENDER-CELL-SIZE" accepts="EXP-RENDER-CELL-SIZE" proof="render.cell" logs="evidence"/>
//   <invariant id="INV-RENDER-DITHER-1" checks="REQ-RENDER-DITHER" accepts="EXP-RENDER-DITHER" proof="render.dither" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — renderLevel for knob readouts]</changes>
// </module>

import Foundation
import AppKit
import CoreGraphics
import HID

/// Renders dynamic images, SF Symbols, files, widgets, and text overlays into JPEG buffers for the AKP03 display buttons.
public struct ImageRenderer {
    
    // 60x60 is the AKP03/AKP03E key image size, measured on hardware with
    // the former `akp03-cli --diagnose-size`; the independent Rust ajazz-sdk uses the same value.
    //
    // Leftover boot-logo pixels around the icons are NOT a size problem — the boot logo is
    // painted across the whole 320x240 panel, while key images only ever cover their own
    // 60x60 cells, so anything in the gaps between cells survives until explicitly cleared.
    // DockController clears the panel on connect for exactly this reason; don't "fix" that
    // symptom by inflating this constant, which just spills each icon outside its cell.
    public static let defaultSize = 60

    /// Nudge applied to the whole rendered cell, in pixels, to compensate for the 60x60 cell
    /// sitting off-centre inside the physical button window.
    ///
    /// Measured on hardware: the cell has roughly a 1px margin on its left and bottom edges
    /// versus about 5px on its top and right, so content drawn dead centre reads as sitting
    /// low and left. Shifting it up and right by half that difference splits the error.
    ///
    /// Positive x is right, positive y is up (the drawing context is bottom-left origin).
    /// Costs a couple of pixels of content on the top and right edges — that is the trade.
    /// Set to 0 to disable.
    ///
    /// Expressed as a fraction of the cell rather than in absolute pixels, so it stays
    /// proportionally correct on a model with a different cell size (the AKP03R Rev 2 uses 64)
    /// and when the diagnostic renders oversized previews. 2px at the AKP03E's 60px cell.
    public static let centeringNudgeFraction: CGFloat = 2.0 / 60.0

    /// The nudge in pixels for a given cell size.
    /// The palette everything is drawn with.
    ///
    /// Read fresh on each render rather than cached, so changing the theme takes effect on the
    /// next repaint without any invalidation plumbing. `SettingsStore` reads are cheap
    /// (`UserDefaults` caches in memory), and this runs at most a few times a second.
    public static var theme: DeckTheme {
        DeckTheme.theme(withID: SettingsStore.shared.deckThemeID)
    }

    public static func centeringNudge(for size: Int) -> CGFloat {
        (CGFloat(size) * centeringNudgeFraction).rounded()
    }
    
    /// Render an `ImageSource` into JPEG data suitable for the specified device button.
    /// - Parameters:
    ///   - source: The image source configuration.
    ///   - title: Optional text overlay (e.g. button label).
    ///   - size: Target resolution (usually 60 or 96).
    ///   - statusColor: Optional status indicator dot (e.g. green for active, red for muted).
    /// - Returns: Encoded JPEG `Data`.
    ///   - pressScale: Shrinks the rendered content toward the centre of the cell while
    ///     keeping the background filled, producing the "pressed" look used by the press
    ///     animation. `1.0` (the default) renders normally.
    ///   - applyCenteringNudge: Whether to offset the drawing to compensate for the cell
    ///     sitting off-centre in the physical button window. Pass `false` when the output is
    ///     *not* going to a physical key — the configurator's on-screen preview draws a plain
    ///     square with nothing to compensate for, so applying it there shifts the content
    ///     off-centre instead of onto centre.
    public static func render(
        source: ImageSource,
        title: String? = nil,
        size: Int = defaultSize,
        statusColor: NSColor? = nil,
        rotate: Bool = false,
        pressScale: CGFloat = 1.0,
        applyCenteringNudge: Bool = true
    ) -> Data? {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)

        // Draw into a bitmap context we own, NOT into `NSImage.lockFocus()`.
        //
        // `lockFocus` draws through shared window-server state and is only safe on the main
        // thread, but this function is called from three different background queues (the
        // render queue, the widget tick, and the GIF tick). A private `CGBitmapContext`
        // pushed onto `NSGraphicsContext.current` — which is per-thread — gives each caller
        // its own isolated drawing destination while letting all the AppKit drawing code
        // below (NSBezierPath, NSAttributedString, NSImage.draw) work unchanged.
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }

        let previousContext = NSGraphicsContext.current
        // `flipped: false` keeps the bottom-left origin that all the drawing code below
        // assumes (positive y is up) — the same convention `lockFocus` provided.
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = previousContext }

        // Compensate for the cell being off-centre in the physical button window. Applied as a
        // context translation rather than by offsetting each draw call, so every icon style —
        // and any added later — gets it without having to remember to.
        //
        // The background fills below are drawn in the *untranslated* rect on purpose (see
        // `backgroundRect`): shifting the fill too would expose an unpainted strip along two
        // edges, which is far more obvious than a two-pixel offset.
        let nudge = applyCenteringNudge ? centeringNudge(for: size) : 0
        context.translateBy(x: nudge, y: nudge)

        // Every background fill uses this rather than `rect`: it is inflated by the nudge on
        // all sides so the translated draw still covers the full cell with no bare strip.
        let backgroundRect = rect.insetBy(dx: -nudge * 2, dy: -nudge * 2)

        // 1. Draw Background & Content
        switch source {
        case .generated(let color, let text):
            let bgColor = NSColor(
                calibratedRed: CGFloat(color.r) / 255.0,
                green: CGFloat(color.g) / 255.0,
                blue: CGFloat(color.b) / 255.0,
                alpha: 1.0
            )
            bgColor.setFill()
            backgroundRect.fill()
            
            let labelToDraw = text ?? title
            if let label = labelToDraw, !label.isEmpty {
                drawText(label, in: rect, size: size, isOverlay: false)
            }
            
        case .sfSymbol(let name):
            theme.iconBackground.nsColor.setFill()
            backgroundRect.fill()
            
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: CGFloat(size) * 0.45, weight: .semibold)
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig) {
                
                let symbolRect = CGRect(
                    x: (CGFloat(size) - symbol.size.width) / 2,
                    y: (title != nil ? CGFloat(size) * 0.28 : (CGFloat(size) - symbol.size.height) / 2),
                    width: symbol.size.width,
                    height: symbol.size.height
                )
                
                let tinted = tint(image: symbol, color: theme.foreground.nsColor)
                tinted.draw(in: symbolRect)
            }
            ditherContext(context, size: size)
            
            if let title = title, !title.isEmpty {
                drawText(title, in: rect, size: size, isOverlay: true)
            }
            
        case .file(let path), .animatedGIF(let path):
            if let fileImage = NSImage(contentsOfFile: path) {
                let fillRect = calculateAspectFillRect(sourceSize: fileImage.size, targetRect: backgroundRect)
                fileImage.draw(in: fillRect)
            } else {
                NSColor.darkGray.setFill()
                backgroundRect.fill()
            }
            ditherContext(context, size: size)
            
            if let title = title, !title.isEmpty {
                drawText(title, in: rect, size: size, isOverlay: true)
            }
            
        case .dynamicWidget(let widgetType):
            drawWidget(widgetType, in: rect, size: size)

        case .appIcon(let bundleIdentifier):
            // Default dark background, matching the SF Symbol style, in case the app
            // can't be resolved (uninstalled, bad bundle ID) or its icon has transparency.
            theme.iconBackground.nsColor.setFill()
            backgroundRect.fill()

            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
                let appIcon = NSWorkspace.shared.icon(forFile: appURL.path)
                let fillRect = calculateAspectFillRect(sourceSize: appIcon.size, targetRect: rect)
                appIcon.draw(in: fillRect)
            } else {
                let symbolConfig = NSImage.SymbolConfiguration(pointSize: CGFloat(size) * 0.4, weight: .regular)
                if let placeholder = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)?
                    .withSymbolConfiguration(symbolConfig) {
                    let placeholderRect = CGRect(
                        x: (CGFloat(size) - placeholder.size.width) / 2,
                        y: (CGFloat(size) - placeholder.size.height) / 2,
                        width: placeholder.size.width,
                        height: placeholder.size.height
                    )
                    tint(image: placeholder,
                         color: theme.secondaryForeground.nsColor).draw(in: placeholderRect)
                }
            }
            ditherContext(context, size: size)

            if let title = title, !title.isEmpty {
                drawText(title, in: rect, size: size, isOverlay: true)
            }
        }
        
        // 2. Notification badge, for keys that point at an app.
        //
        // Drawn from the *icon source* rather than the action, so a key showing an app's icon
        // badges regardless of what pressing it actually does — which is what someone glancing
        // at the deck would expect.
        if case .appIcon(let bundleIdentifier) = source,
           let badgeText = DockBadgeReader.shared.badge(forBundleIdentifier: bundleIdentifier) {
            drawBadge(badgeText, in: rect, size: size)
        }

        // 3. Draw Status Indicator Dot if provided
        if let status = statusColor {
            // Bottom-left, deliberately NOT the top-right. That corner belongs to the
            // notification badge — by iOS and Dock convention, and because that is where a
            // user looks for a count. Drawn there, the two overlapped and the status dot sat
            // squarely on top of the number.
            let dotRadius: CGFloat = CGFloat(size) * 0.10
            let inset = badgeInset(for: size)
            let center = CGPoint(x: inset + dotRadius, y: inset + dotRadius)
            if SettingsStore.shared.ditherStyle.matrixSize != nil {
                drawDitheredDot(center: center, radius: dotRadius, color: status, size: size)
            } else {
                let path = NSBezierPath(ovalIn: CGRect(x: inset, y: inset,
                                                       width: dotRadius * 2, height: dotRadius * 2))
                status.setFill()
                path.fill()
                theme.iconBackground.nsColor.setStroke()
                path.lineWidth = 1.0
                path.stroke()
            }
        }

        // Flush the AppKit drawing into the bitmap before reading it back.
        NSGraphicsContext.current?.flushGraphics()

        guard let cgImage = context.makeImage() else { return nil }

        var finalImage = pressScale < 1.0
            ? (shrunkTowardCentre(cgImage, scale: pressScale) ?? cgImage)
            : cgImage
        if rotate, let rotated = try? ImageEncoder.rotateImage90DegreesClockwise(finalImage) {
            finalImage = rotated
        }

        // Device cells are exactly `size` square; anything else is silently cropped or
        // stretched by the firmware.
        Evidence.emit("render.cell", module: "Core.ImageRenderer", inv: "INV-RENDER-CELL-1",
                      req: "REQ-RENDER-CELL-SIZE", exp: "EXP-RENDER-CELL-SIZE",
                      verdict: finalImage.width == size && finalImage.height == size ? .pass : .fail,
                      data: ["size": "\(size)", "out": "\(finalImage.width)x\(finalImage.height)", "rotate": "\(rotate)"],
                      human: "key image rendered at the cell size")
        return try? ImageEncoder.encodeToJPEG(finalImage, quality: 0.9)
    }
    
    // MARK: - Dithering

    /// Dither dots along a cell side: 60, so one dot per physical pixel on the 60px key. The
    /// first version used 30 (2px dots), which read as a pattern but cost too much detail.
    public static let ditherGrid = 60

    /// How far a saturated colour's brightness is lifted towards its brightest channel.
    static let saturationBoost = 0.5

    /// Bayer matrices, as normalised thresholds. An ordered dither reads as a regular dot
    /// pattern, which is the look wanted here, rather than the noise of error diffusion.
    private static let bayerMatrices: [Int: [Double]] = [4: bayer(4), 8: bayer(8)]

    /// Recursive Bayer construction: each step tiles the previous matrix four times.
    static func bayer(_ n: Int) -> [Double] {
        var m = [0], size = 1
        while size < n {
            var next = [Int](repeating: 0, count: size * size * 4)
            for y in 0..<size {
                for x in 0..<size {
                    let v = m[y * size + x] * 4
                    next[y * 2 * size + x] = v
                    next[y * 2 * size + x + size] = v + 2
                    next[(y + size) * 2 * size + x] = v + 3
                    next[(y + size) * 2 * size + x + size] = v + 1
                }
            }
            m = next
            size *= 2
        }
        return m.map { (Double($0) + 0.5) / Double(n * n) }
    }

    /// Redraws everything currently in `context` as an ink-and-accent dither on the theme's icon
    /// backdrop, so every icon — SF Symbols, app icons, photos, GIF frames — passes through the
    /// same filter and reads as part of the panel instead of as a stock picture.
    ///
    /// Operates on the context's own pixels (premultiplied ARGB, as `render` creates it).
    /// Widgets and colour cells are not passed through: they are already drawn in the style.
    static func ditherContext(_ context: CGContext, size: Int) {
        let style = SettingsStore.shared.ditherStyle
        guard let n = style.matrixSize, let matrix = bayerMatrices[n] else { return }
        NSGraphicsContext.current?.flushGraphics()
        guard let data = context.data else { return }
        let width = context.width, height = context.height, stride = context.bytesPerRow
        let px = data.bindMemory(to: UInt8.self, capacity: stride * height)
        let block = max(1, Int((Double(size) / Double(ditherGrid)).rounded()))
        let on = theme.foreground, off = theme.iconBackground, accent = theme.clockAccent

        let cols = (width + block - 1) / block, rows = (height + block - 1) / block

        // Pass 1: average luminance and saturation per dot.
        var lums = [Double](repeating: 0, count: cols * rows)
        var sats = [Double](repeating: 0, count: cols * rows)
        for by in 0..<rows {
            for bx in 0..<cols {
                var sum = 0.0, n = 0.0, rs = 0.0, gs = 0.0, bs = 0.0
                for y in (by * block)..<min(height, (by + 1) * block) {
                    for x in (bx * block)..<min(width, (bx + 1) * block) {
                        let i = y * stride + x * 4
                        // Premultiplied, so a transparent pixel reads as black — the backdrop.
                        let r = Double(px[i + 1]) / 255, g = Double(px[i + 2]) / 255, b = Double(px[i + 3]) / 255
                        sum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                        rs += r; gs += g; bs += b
                        n += 1
                    }
                }
                let hi = max(rs, gs, bs), lo = min(rs, gs, bs)
                let sat = hi > 0 ? (hi - lo) / hi : 0
                sats[by * cols + bx] = sat
                // Luminance pulled halfway towards the brightest channel, by saturation: a
                // vivid blue (Safari, Telegram) has low luminance and came out as a dark hole
                // in a light frame. Half, not all — the full boost flattened the icons (probe
                // `docs/design/dither-probe-02.png`, variants L vs M).
                let l = sum / max(n, 1)
                lums[by * cols + bx] = l + Self.saturationBoost * sat * (hi / max(n, 1) - l)
            }
        }

        // Stretch contrast over the picture itself, ignoring the backdrop. An app icon is
        // usually a light shape on its own coloured tile (Claude's orange, NVIDIA's green);
        // mapped by absolute brightness the tile fills solid and the shape disappears.
        // Stretching between the tile and the shape keeps the shape. A flat symbol has no
        // spread to stretch, so it keeps the plain mapping.
        let content = lums.filter { $0 > 0.12 }.sorted()
        var low = 0.12, high = 0.82
        if content.count > 8 {
            let p10 = content[content.count / 10]
            let p97 = content[min(content.count - 1, content.count * 97 / 100)]
            if p97 - p10 > 0.25 { low = p10; high = p97 }
        }

        // Pass 2: one colour per dot against the ordered threshold.
        for by in 0..<rows {
            for bx in 0..<cols {
                let lum = max(0, min(1, (lums[by * cols + bx] - low) / max(high - low, 0.01)))
                let threshold = matrix[(by % n) * n + (bx % n)]
                // Coloured parts of the source light up in the accent, neutral parts in ink: an
                // app's coloured tile stays distinguishable from the white mark on it, with
                // the panel's one accent colour instead of the app's own.
                let c = lum <= threshold ? off : (style.usesAccent && sats[by * cols + bx] > 0.45 ? accent : on)
                for y in (by * block)..<min(height, (by + 1) * block) {
                    for x in (bx * block)..<min(width, (bx + 1) * block) {
                        let i = y * stride + x * 4
                        px[i] = 255; px[i + 1] = c.r; px[i + 2] = c.g; px[i + 3] = c.b
                    }
                }
            }
        }

        // Proof: every pixel is one of the palette colours. Scanned only when evidence is being
        // collected, so the render path pays nothing for it in normal use.
        if Evidence.currentSink != nil {
            let palette = Set([on, off, accent].map { [$0.r, $0.g, $0.b] })
            var stray = 0
            for y in 0..<height { for x in 0..<width {
                let i = y * stride + x * 4
                if !palette.contains([px[i + 1], px[i + 2], px[i + 3]]) { stray += 1 }
            } }
            Evidence.emit("render.dither", module: "Core.ImageRenderer", inv: "INV-RENDER-DITHER-1",
                          req: "REQ-RENDER-DITHER", exp: "EXP-RENDER-DITHER", verdict: stray == 0 ? .pass : .fail,
                          data: ["style": style.rawValue, "size": "\(size)", "stray_pixels": "\(stray)"],
                          human: "icon reduced to the theme palette only")
        }
    }

    /// The status indicator in the dither's own language: a solid core whose dots thin out
    /// towards the rim on the Bayer grid, so it reads as part of the dithered icon rather than
    /// a flat sticker on top of it. Drawn on a cleared disc so the icon's dots don't merge in.
    static func drawDitheredDot(center: CGPoint, radius: CGFloat, color: NSColor, size: Int) {
        let n = SettingsStore.shared.ditherStyle.matrixSize ?? 8
        let matrix = bayerMatrices[n] ?? bayer(n)
        let block = max(1, CGFloat(size) / CGFloat(ditherGrid)).rounded()
        let outer = radius + block * 1.5

        // Backdrop disc: separates the indicator from the icon behind it.
        theme.iconBackground.nsColor.setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - outer, y: center.y - outer,
                                    width: outer * 2, height: outer * 2)).fill()

        color.setFill()
        let cells = Int((radius / block).rounded(.up))
        let cx = Int((center.x / block).rounded()), cy = Int((center.y / block).rounded())
        for gy in (cy - cells)...(cy + cells) {
            for gx in (cx - cells)...(cx + cells) {
                let dx = (CGFloat(gx) + 0.5) * block - center.x
                let dy = (CGFloat(gy) + 0.5) * block - center.y
                let r = (dx * dx + dy * dy).squareRoot() / radius
                guard r <= 1 else { continue }
                // Fully lit inside half the radius, fading to a quarter at the rim.
                let density = r < 0.5 ? 1.0 : 1.0 - Double((r - 0.5) / 0.5) * 0.75
                let threshold = matrix[(((gy % n) + n) % n) * n + (((gx % n) + n) % n)]
                if density > threshold {
                    CGRect(x: CGFloat(gx) * block, y: CGFloat(gy) * block, width: block, height: block).fill()
                }
            }
        }
    }

    /// The same filter for an image that did not come through `render` (GIF frames).
    public static func dithered(_ image: CGImage, size: Int) -> CGImage {
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ditherContext(context, size: size)
        return context.makeImage() ?? image
    }

    /// Produces the "pressed" variant of an already-rendered cell: the same image scaled down
    /// toward the centre, on a background that still fills the whole cell.
    ///
    /// The background colour is **sampled from the finished image's corner pixel** rather than
    /// re-derived from the `ImageSource`. That one trick handles every icon style uniformly —
    /// the flat colour of a generated cell, the dark backdrop behind an SF Symbol or an app
    /// icon, the widget backdrop — without this function needing to know which style it is
    /// looking at, and without duplicating the background logic from `render`. For a
    /// photographic image the corner pixel just reads as a matte, which looks intentional.
    ///
    /// Returns nil if a context can't be made, in which case the caller falls back to the
    /// unscaled image (no animation, rather than no image).
    private static func shrunkTowardCentre(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let width = image.width
        let height = image.height

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }

        // Fill with the corner colour first so the shrunken content sits on a full-bleed
        // background instead of black bars.
        context.setFillColor(cornerColor(of: image) ?? CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let inset = CGFloat(width) * (1.0 - scale) / 2.0
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: inset,
                                       y: inset,
                                       width: CGFloat(width) - inset * 2,
                                       height: CGFloat(height) - inset * 2))
        return context.makeImage()
    }

    /// Reads the top-left pixel of `image` as a colour. Used as the stand-in for "the
    /// background colour of this cell" — see `shrunkTowardCentre`.
    private static func cornerColor(of image: CGImage) -> CGColor? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }

        // Offset the image so its top-left pixel is the one that lands in our 1x1 context
        // (CGContext's origin is bottom-left, hence the negative y). No interpolation, so we
        // read that single pixel exactly rather than an average of its neighbours.
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: -(image.height - 1),
                                       width: image.width, height: image.height))

        // `premultipliedFirst` WITHOUT a byte-order flag means bytes are laid out A, R, G, B
        // — not the B, G, R, A you get with `byteOrder32Little`. Reading it as the latter is
        // how this first shipped, which sampled the alpha byte as blue and tinted every
        // pressed cell bright blue.
        //
        // Built in DeviceRGB, matching the context it was sampled from and the context it
        // will be filled into. `CGColor(red:green:blue:alpha:)` would produce an *sRGB*
        // colour, and filling a DeviceRGB context with it converts between colour spaces —
        // shifting the pressed background a few points off the colour it is meant to match.
        return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
                       components: [CGFloat(pixel[1]) / 255.0,
                                    CGFloat(pixel[2]) / 255.0,
                                    CGFloat(pixel[3]) / 255.0,
                                    1.0])
    }

    /// Draws a notification badge in the top-right of the cell.
    ///
    /// Sized to the text rather than fixed, so "3" gets a circle and "99+" gets a capsule
    /// instead of being squeezed or clipped. At 60px there is only room for about three
    /// characters; anything longer is truncated to two plus an ellipsis, which still reads as
    /// "a lot" — the exact number stops mattering well before then.
    /// Internal rather than private so its geometry can be unit-tested: badges only appear
    /// when a real app happens to have unread items, which is not a state a test can arrange.
    /// Margin corner decorations keep from the cell edge, big enough that the centering nudge
    /// cannot push them outside it.
    private static func badgeInset(for size: Int) -> CGFloat {
        centeringNudge(for: size) + CGFloat(size) * 0.02
    }

    static func drawBadge(_ text: String, in rect: CGRect, size: Int) {
        let display = text.count > 3 ? String(text.prefix(2)) + "\u{2026}" : text

        let fontSize = CGFloat(size) * 0.22
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let attributed = NSAttributedString(string: display, attributes: attributes)
        let textSize = attributed.size()

        let height = fontSize * 1.5
        let width = max(height, textSize.width + fontSize * 0.7)
        // Inset by at least the centering nudge. The whole context is translated up and right
        // by that much, so a badge sitting flush against the edge gets pushed off it — which
        // is exactly what happened: the first real badge rendered clipped on two sides.
        let inset = badgeInset(for: size)
        let badgeRect = CGRect(x: CGFloat(size) - width - inset,
                               y: CGFloat(size) - height - inset,
                               width: width,
                               height: height)

        // A ring in the cell's background colour separates the badge from a busy icon
        // underneath it, the same way the Dock's badge does against the wallpaper.
        let capsule = NSBezierPath(roundedRect: badgeRect,
                                   xRadius: height / 2, yRadius: height / 2)
        theme.iconBackground.nsColor.setStroke()
        capsule.lineWidth = 2
        capsule.stroke()

        NSColor.systemRed.setFill()
        capsule.fill()

        attributed.draw(at: CGPoint(x: badgeRect.midX - textSize.width / 2,
                                    y: badgeRect.midY - textSize.height / 2))
    }

    // MARK: - Widget Rendering
    
    public static func drawWidget(_ type: WidgetType, in rect: CGRect, size: Int) {
        // Dark metallic background. Over-filled for the same reason as the other backgrounds:
        // the context is translated by the centering nudge, so a fill of exactly `rect` would
        // leave a bare strip on two edges.
        theme.widgetBackground.nsColor.setFill()
        let overfill = centeringNudge(for: size) * 2
        rect.insetBy(dx: -overfill, dy: -overfill).fill()

        drawPanelWidget(type, in: rect, size: size)
    }

    /// Test hook: when set, every percentage gauge draws this reading instead of the live one.
    ///
    /// Layout tests need a stable input. A segmented gauge's ink — and so its centroid — moves
    /// a long way with the reading itself, from no segments lit to all twelve, so measuring it
    /// against live CPU and disk load tested the machine rather than the layout: the same test
    /// passed and failed ten minutes apart. Internal, so only reachable via `@testable import`.
    static var fixedGaugeReadingForTesting: Double?

    // MARK: - Panel widgets (industrial theme)

    /// Probe-03 instrument-panel layout, shared by every widget in the industrial theme:
    ///
    /// ```
    /// CPU        LOAD     ← label left (dim), tag right (accent or dim)
    ///     68%             ← reading in the dot-matrix face
    /// ▮▮▮▮▮▮▮▯▯▯▯▯         ← level bar, or a footer line for non-gauge widgets
    /// ```
    ///
    /// Every tag and footer is real data (used GB, weekday, time zone, interface state) —
    /// nothing is decoration.
    private enum Panel {
        static let inset: CGFloat = 0.09
        static let topCenterY: CGFloat = 0.84
        static let topFont: CGFloat = 0.135
        static let readingCenterY: CGFloat = 0.50
        static let readingFont: CGFloat = 0.30
        static let barY: CGFloat = 0.13
        static let barHeight: CGFloat = 0.10
        static let footerCenterY: CGFloat = 0.17
        static let footerFont: CGFloat = 0.11
    }

    private static func drawPanelWidget(_ type: WidgetType, in rect: CGRect, size: Int) {
        let s = CGFloat(size)
        let dim = theme.secondaryForeground.nsColor
        let accent = theme.clockAccent.nsColor

        func gauge(_ title: String, _ tag: String, tagIsAccent: Bool, _ percentage: Double, accent: NSColor) {
            let percentage = fixedGaugeReadingForTesting ?? percentage
            let critical = percentage >= DeckTheme.segmentCriticalPercentage
            drawPanelTop(title, tag, tagColor: tagIsAccent ? accent : dim, size: size)
            drawPanelReading("\(Int(percentage.rounded()))%", color: critical ? accent : theme.foreground.nsColor,
                             fontSize: s * Panel.readingFont, size: size)
            drawPanelBar(percentage: percentage, accent: accent, size: size)
        }

        switch type {
        case .cpu:
            gauge("CPU", "LOAD", tagIsAccent: true, SystemMetricsProvider.getCPUUsage(), accent: theme.cpuAccent.nsColor)
        case .ram:
            let (pct, used, _) = SystemMetricsProvider.getRAMUsage()
            gauge("RAM", String(format: "%.1fG", used), tagIsAccent: false, pct, accent: theme.ramAccent.nsColor)
        case .disk:
            let (pct, used, _) = SystemMetricsProvider.getDiskUsage()
            gauge("DISK", String(format: "%.0fG", used), tagIsAccent: false, pct, accent: theme.diskAccent.nsColor)
        case .battery:
            let (pct, charging, present) = SystemMetricsProvider.getBatteryInfo()
            if present {
                // Low battery overrides the theme accent: a warning must not be toned down.
                let a: NSColor = pct <= 20 ? .systemRed : theme.batteryAccent.nsColor
                gauge("BATT", charging ? "CHRG" : "", tagIsAccent: true, pct, accent: a)
            } else {
                drawPanelTop("BATT", "", tagColor: dim, size: size)
                drawPanelReading("N/A", color: dim, fontSize: s * Panel.readingFont * 0.8, size: size)
                drawPanelFooter("NO BATTERY", size: size)
            }
        case .clock:
            let now = Date()
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            let time = f.string(from: now)
            f.dateFormat = "EEE d"
            let date = f.string(from: now).uppercased()
            drawPanelTop("TIME", date, tagColor: accent, size: size)
            drawPanelReading(time, color: theme.foreground.nsColor, fontSize: s * 0.25, size: size)
            drawPanelFooter(Self.utcOffsetLabel(), size: size)
        case .network:
            let (down, up) = SystemMetricsProvider.getNetworkThroughput()
            drawPanelTop("NET", "TRAFFIC", tagColor: dim, size: size)
            drawPanelLine("\u{2193} " + formatRate(down), centerY: 0.58, color: theme.downloadAccent.nsColor, size: size)
            drawPanelLine("\u{2191} " + formatRate(up), centerY: 0.38, color: theme.foreground.nsColor, size: size)
            drawPanelFooter(SystemMetricsProvider.primaryInterfaceLabel(), size: size)
        case .nowPlaying:
            guard let track = NowPlayingProvider.shared.snapshot else {
                drawPanelTop("MUSIC", "IDLE", tagColor: dim, size: size)
                drawPanelReading("--", color: dim, fontSize: s * Panel.readingFont, size: size)
                return
            }
            drawPanelTop(track.source.uppercased(), track.isPlaying ? "PLAY" : "PAUSE",
                         tagColor: track.isPlaying ? accent : dim, size: size)
            drawPanelLine(track.title, centerY: 0.52, color: theme.foreground.nsColor, size: size)
            drawPanelFooter(track.artist.uppercased(), size: size)
        case .microphone:
            // Live is what needs attention in a call, so it carries the accent. On an input the
            // Mac cannot mute, the honest reading is whether an app is using the mic at all.
            switch InputDevices.microphoneMuted() {
            case .some(false):
                drawPanelTop("MIC", "SYSTEM", tagColor: dim, size: size)
                drawPanelReading("LIVE", color: accent, fontSize: s * 0.22, size: size)
                drawPanelFooter("ALL APPS HEAR", size: size)
            case .some(true):
                drawPanelTop("MIC", "SYSTEM", tagColor: dim, size: size)
                drawPanelReading("MUTE", color: theme.foreground.nsColor, fontSize: s * 0.22, size: size)
                drawPanelFooter("ALL APPS", size: size)
            case .none:
                let on = InputDevices.microphoneInUse()
                drawPanelTop("MIC", on ? "IN USE" : "IDLE", tagColor: on ? accent : dim, size: size)
                drawPanelReading(on ? "ON" : "OFF", color: on ? accent : theme.foreground.nsColor,
                                 fontSize: s * Panel.readingFont, size: size)
                drawPanelFooter("NO MUTE", size: size)
            }
        case .camera:
            let on = InputDevices.cameraInUse()
            drawPanelTop("CAM", on ? "IN USE" : "IDLE", tagColor: on ? accent : dim, size: size)
            drawPanelReading(on ? "ON" : "OFF", color: on ? accent : theme.foreground.nsColor,
                             fontSize: s * Panel.readingFont, size: size)
            drawPanelFooter(on ? "AN APP HAS IT" : "NO APP", size: size)
        }
    }

    /// A transient level readout — what a knob shows on a key while it turns: label, the value in
    /// the dot-matrix face, the segmented bar. Same panel layout as the widgets, so it reads as one
    /// of them. Muted shows "MUTE" and an empty bar.
    /// - Parameter fixed: the output has no volume the Mac can read (many audio interfaces);
    ///   shows "FIXED" and this text (the device name) instead of a number.
    public static func renderLevel(title: String, percentage: Double, muted: Bool, fixed: String? = nil,
                                   size: Int = defaultSize, rotate: Bool = false) -> Data? {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = previous }
        let nudge = centeringNudge(for: size)
        context.translateBy(x: nudge, y: nudge)
        theme.widgetBackground.nsColor.setFill()
        rect.insetBy(dx: -nudge * 2, dy: -nudge * 2).fill()

        let accent = theme.clockAccent.nsColor
        let value = max(0, min(100, percentage))
        if let device = fixed {
            drawPanelTop(title, "FIXED", tagColor: theme.secondaryForeground.nsColor, size: size)
            drawPanelReading("--", color: theme.secondaryForeground.nsColor, fontSize: CGFloat(size) * Panel.readingFont, size: size)
            drawPanelFooter(device.uppercased(), size: size)
        } else {
            drawPanelTop(title, muted ? "MUTE" : "LEVEL", tagColor: muted ? accent : theme.secondaryForeground.nsColor, size: size)
            drawPanelReading(muted ? "--" : "\(Int(value.rounded()))", color: muted ? theme.secondaryForeground.nsColor : theme.foreground.nsColor,
                             fontSize: CGFloat(size) * Panel.readingFont, size: size)
            drawPanelBar(percentage: muted ? 0 : value, accent: accent, size: size)
        }
        NSGraphicsContext.current?.flushGraphics()

        guard var image = context.makeImage() else { return nil }
        if rotate, let r = try? ImageEncoder.rotateImage90DegreesClockwise(image) { image = r }
        return try? ImageEncoder.encodeToJPEG(image, quality: 0.9)
    }

    /// A knob's mode, shown while switching: "MODE" and "2/3" on top, the first letters of the
    /// name in the dot-matrix face, the whole name below.
    public static func renderMode(name: String, position: Int, of count: Int,
                                  size: Int = defaultSize, rotate: Bool = false) -> Data? {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = previous }
        let nudge = centeringNudge(for: size)
        context.translateBy(x: nudge, y: nudge)
        theme.widgetBackground.nsColor.setFill()
        rect.insetBy(dx: -nudge * 2, dy: -nudge * 2).fill()

        let upper = name.uppercased()
        drawPanelTop("MODE", "\(position)/\(count)", tagColor: theme.clockAccent.nsColor, size: size)
        drawPanelReading(String(upper.filter { !$0.isWhitespace && $0 != "-" }.prefix(4)), color: theme.foreground.nsColor,
                         fontSize: CGFloat(size) * Panel.readingFont * 0.8, size: size)
        drawPanelFooter(upper, size: size)
        NSGraphicsContext.current?.flushGraphics()

        guard var image = context.makeImage() else { return nil }
        if rotate, let r = try? ImageEncoder.rotateImage90DegreesClockwise(image) { image = r }
        return try? ImageEncoder.encodeToJPEG(image, quality: 0.9)
    }

    /// "UTC+2"-style label for the local zone — what the clock is actually showing.
    private static func utcOffsetLabel() -> String {
        let seconds = TimeZone.current.secondsFromGMT()
        let h = seconds / 3600, m = abs(seconds % 3600) / 60
        let sign = seconds >= 0 ? "+" : "-"
        return m == 0 ? "UTC\(sign)\(abs(h))" : String(format: "UTC%@%d:%02d", sign, abs(h), m)
    }

    /// The dot-matrix face when it is installed (the app registers Doto at launch), otherwise
    /// a monospaced fallback so a missing font degrades to legible rather than to nothing.
    private static func dotFont(ofSize size: CGFloat) -> NSFont {
        NSFontManager.shared.font(withFamily: "Doto", traits: [], weight: 12, size: size)
            ?? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .heavy)
    }

    private static func monoFont(ofSize size: CGFloat, bold: Bool = true) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .semibold)
    }

    private static func drawString(_ text: String, font: NSFont, color: NSColor,
                                   alignment: NSTextAlignment, centerY: CGFloat, size: Int) {
        let s = CGFloat(size)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let h = str.size().height
        let inset = s * Panel.inset
        str.draw(in: CGRect(x: inset, y: centerY * s - h / 2, width: s - inset * 2, height: h))
    }

    private static func drawPanelTop(_ label: String, _ tag: String, tagColor: NSColor, size: Int) {
        let font = monoFont(ofSize: CGFloat(size) * Panel.topFont)
        drawString(label, font: font, color: theme.secondaryForeground.nsColor, alignment: .left,
                   centerY: Panel.topCenterY, size: size)
        if !tag.isEmpty {
            drawString(tag, font: monoFont(ofSize: CGFloat(size) * Panel.topFont * 0.85), color: tagColor,
                       alignment: .right, centerY: Panel.topCenterY, size: size)
        }
    }

    private static func drawPanelReading(_ text: String, color: NSColor, fontSize: CGFloat, size: Int) {
        drawString(text, font: dotFont(ofSize: fontSize), color: color, alignment: .center,
                   centerY: Panel.readingCenterY, size: size)
    }

    private static func drawPanelLine(_ text: String, centerY: CGFloat, color: NSColor, size: Int) {
        drawString(text, font: monoFont(ofSize: CGFloat(size) * 0.16), color: color, alignment: .left,
                   centerY: centerY, size: size)
    }

    private static func drawPanelFooter(_ text: String, size: Int) {
        drawString(text, font: monoFont(ofSize: CGFloat(size) * Panel.footerFont, bold: false),
                   color: theme.secondaryForeground.nsColor, alignment: .center,
                   centerY: Panel.footerCenterY, size: size)
    }

    private static func drawPanelBar(percentage: Double, accent: NSColor, size: Int) {
        let s = CGFloat(size)
        let count = 12
        let width = s * (1 - Panel.inset * 2)
        let gap = max(1.0, s * 0.016)
        let seg = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        for i in 0..<count {
            let r = CGRect(x: s * Panel.inset + CGFloat(i) * (seg + gap), y: s * Panel.barY,
                           width: seg, height: s * Panel.barHeight)
            switch DeckTheme.segmentFill(index: i, count: count, percentage: percentage) {
            case .accent: accent.setFill()
            case .normal: theme.foreground.nsColor.setFill()
            case .off: theme.gaugeTrack.nsColor.setFill()
            }
            r.fill()
        }
    }

    /// Formats a bytes/sec rate into a compact human-readable string (e.g. "1.2M/s", "340K/s").
    private static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1024.0 * 1024.0 {
            return String(format: "%.1fM/s", bytesPerSec / (1024.0 * 1024.0))
        } else if bytesPerSec >= 1024.0 {
            return String(format: "%.0fK/s", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.0fB/s", bytesPerSec)
        }
    }

    // MARK: - Helpers
    
    private static func drawText(_ text: String, in rect: CGRect, size: Int, isOverlay: Bool) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineBreakMode = .byTruncatingTail
        
        let fontSize: CGFloat = isOverlay ? CGFloat(size) * 0.18 : CGFloat(size) * 0.22
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.foreground.nsColor,
            .paragraphStyle: paragraphStyle,
            .strokeColor: theme.iconBackground.nsColor,
            .strokeWidth: isOverlay ? -2.0 : 0.0
        ]
        
        let attrString = NSAttributedString(string: text, attributes: attributes)
        let textHeight = attrString.size().height
        
        let textRect: CGRect
        if isOverlay {
            textRect = CGRect(x: 2, y: 3, width: CGFloat(size) - 4, height: textHeight)
        } else {
            textRect = CGRect(x: 2, y: (CGFloat(size) - textHeight) / 2, width: CGFloat(size) - 4, height: textHeight)
        }
        
        attrString.draw(in: textRect)
    }
    
    private static func tint(image: NSImage, color: NSColor) -> NSImage {
        let tinted = NSImage(size: image.size)
        tinted.lockFocus()
        color.set()
        let imageRect = NSRect(origin: .zero, size: image.size)
        imageRect.fill()
        image.draw(in: imageRect, from: .zero, operation: .destinationIn, fraction: 1.0)
        tinted.unlockFocus()
        return tinted
    }
    
    private static func calculateAspectFillRect(sourceSize: CGSize, targetRect: CGRect) -> CGRect {
        // A zero/degenerate source size (corrupt or unreadable image file that still produced
        // an NSImage shell) would make every division below NaN, and drawing into a NaN rect
        // produces garbage or a CoreGraphics error spew. Fall back to filling the cell.
        guard sourceSize.width > 0, sourceSize.height > 0 else { return targetRect }
        let sourceAspect = sourceSize.width / sourceSize.height
        let targetAspect = targetRect.width / targetRect.height
        
        var drawRect = targetRect
        if sourceAspect > targetAspect {
            let width = targetRect.height * sourceAspect
            drawRect.origin.x = (targetRect.width - width) / 2
            drawRect.size.width = width
        } else {
            let height = targetRect.width / sourceAspect
            drawRect.origin.y = (targetRect.height - height) / 2
            drawRect.size.height = height
        }
        return drawRect
    }
}
