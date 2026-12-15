// <module id="App.KeyPreviewImage" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Live image of one key in the mockup, from the same renderer as the device.</purpose>
//   <context>Static keys run no clock; widgets refresh at 1 Hz and GIFs at 10 fps. The config fingerprint is encoded with sorted keys, or it changes on every evaluation.</context>
//   <map>
//     <symbol name="KeyPreviewImage">Shows a live image of what a key actually looks like on the device</symbol>
//     <symbol name="GIFPreviewFrames">Decodes an animated GIF's frames once, at preview size, and remembers them</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — identity logic moved to Core.ViewIdentity]</changes>
// </module>

import SwiftUI
import AppKit
import ImageIO
import Core
import HID

/// Shows a live image of what a key actually looks like on the device.
///
/// The image comes from `DockController.previewImage(forButton:pixelSize:)`, which is the same
/// renderer that feeds the hardware — so what the mockup shows is what the deck shows, theme
/// colours, gauge needles, notification badges and all. The mockup used to draw its own
/// approximation of each key, which showed the user's *intent* rather than the result.
///
/// ## What refreshes, and how often
///
/// Static sources — a symbol, a colour, an image file, an app icon — are rendered once and
/// only re-rendered when the button's configuration changes. Only live sources cost anything
/// on a timer:
///
/// - **Live widgets** redraw once a second, as on the device.
/// - **Animated GIFs** step at 10 fps from cached frames. That approximates the GIF's own
///   timing, which is fine for a thumbnail and avoids a second clock beside `GIFAnimator`'s.
///
/// Each live key runs its own `TimelineView`, which stops when the configurator window closes
/// rather than redrawing keys nobody is looking at; static keys run no clock at all.
struct KeyPreviewImage: View {
    @ObservedObject var controller: DockController
    let index: Int
    /// On-screen size in points. The render is done at twice this for Retina crispness.
    let side: CGFloat

    @State private var image: NSImage?
    @State private var gifFrames: [NSImage] = []

    private var config: ButtonConfig? { controller.activePage?.buttons[index] }

    /// Live sources get their own clock; static keys get none and cost nothing while the
    /// window is open. One shared 8 Hz clock for the whole mockup used to re-evaluate every
    /// key, tag and knob eight times a second even on a page with no widget or GIF at all.
    private enum Clock { case none, widget, gif }
    private var clock: Clock {
        switch config?.imageSource {
        case .dynamicWidget: return .widget
        case .animatedGIF: return gifFrames.count > 1 ? .gif : .none
        default: return .none
        }
    }

    /// Widgets refresh once a second, like the device. GIFs step at 10 fps — an
    /// approximation of the GIF's own timing, which is fine for a thumbnail.
    private static let widgetInterval: TimeInterval = 1.0
    private static let gifInterval: TimeInterval = 0.1

    var body: some View {
        Group {
            switch clock {
            case .none:
                content(gifFrame: 0)
            case .widget:
                TimelineView(.periodic(from: .now, by: Self.widgetInterval)) { context in
                    content(gifFrame: 0)
                        .onChange(of: context.date) { _ in refresh(force: false) }
                }
            case .gif:
                TimelineView(.periodic(from: .now, by: Self.gifInterval)) { context in
                    content(gifFrame: Int(context.date.timeIntervalSinceReferenceDate / Self.gifInterval))
                }
            }
        }
        .frame(width: side, height: side)
        .onAppear { refresh(force: true) }
        // `configFingerprint` changes whenever this key is reconfigured, including edits made
        // from the inspector while the mockup is on screen.
        .onChange(of: configFingerprint) { _ in refresh(force: true) }
        // Catches changes that leave the config untouched but alter the rendering: an OBS
        // state change, a page switch, a dither style change.
        .onChange(of: controller.previewRevision) { _ in refresh(force: true) }
    }

    @ViewBuilder
    private func content(gifFrame: Int) -> some View {
        if case .animatedGIF = config?.imageSource, !gifFrames.isEmpty {
            Image(nsImage: gifFrames[gifFrame % gifFrames.count])
                .resizable()
                .interpolation(.high)
        } else if let image = image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        } else {
            // No configuration yet: show the key's number, so the grid is still navigable.
            Text("\(index + 1)")
                .font(.system(size: side * 0.22, weight: .bold))
                .foregroundColor(.white.opacity(0.3))
        }
    }

    /// A cheap value that changes whenever the button's rendered appearance could change.
    /// Encoding the config is simpler and more reliable than trying to enumerate the fields
    /// that affect rendering, and it runs only when SwiftUI re-evaluates the view.
    ///
    /// Keys are sorted: without that, dictionaries inside the config encode in a different
    /// order on each call, the fingerprint "changed" on every body evaluation, and every key
    /// was fully re-rendered — dither included — eight times a second on the main thread.
    private var configFingerprint: String {
        ViewIdentity.fingerprint(of: config)
    }

    private func refresh(force: Bool) {
        if force, case .animatedGIF(let path) = config?.imageSource {
            gifFrames = GIFPreviewFrames.frames(atPath: path, side: Int(side * 2))
        } else if force {
            gifFrames = []
        }
        image = controller.previewImage(forButton: index, pixelSize: Int(side * 2))
    }
}

/// Decodes an animated GIF's frames once, at preview size, and remembers them.
///
/// Separate from `GIFAnimator`, which owns playback on the device: its frames are JPEG-encoded
/// and pre-rotated for the hardware's portrait framebuffer, so they would appear on their side
/// here. The duplication is small and buys the preview independence from device state — the
/// mockup animates whether or not a deck is plugged in.
enum GIFPreviewFrames {
    /// Frames are keyed by path and size; a GIF is decoded at most once per size per session.
    private static var cache: [String: [NSImage]] = [:]
    /// Beyond this, a GIF is previewed as a still. Long GIFs are rare as key images, and
    /// holding hundreds of decoded frames to animate a thumbnail is not a trade worth making.
    private static let maximumFrames = 120

    static func frames(atPath path: String, side: Int) -> [NSImage] {
        let key = "\(path)|\(side)|\(SettingsStore.shared.ditherStyle.rawValue)"
        if let cached = cache[key] { return cached }

        guard FileManager.default.fileExists(atPath: path),
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
        else {
            cache[key] = []
            return []
        }

        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= maximumFrames else {
            cache[key] = []
            return []
        }

        let size = CGSize(width: side, height: side)
        let frames = (0..<count).compactMap { index -> NSImage? in
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil),
                  // Same aspect-fill policy the device uses, so the preview is not cropped
                  // differently from the hardware.
                  let filled = try? ImageEncoder.resizeImageAspectFill(cgImage, width: side, height: side)
            else { return nil }
            return NSImage(cgImage: ImageRenderer.dithered(filled, size: Int(side)), size: size)
        }

        cache[key] = frames
        return frames
    }
}
