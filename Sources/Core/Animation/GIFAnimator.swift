// <module id="Core.GIFAnimator" version="1.0.0" domain="DOM-RENDER" layer="LAY-ENGINE">
//   <purpose>Plays animated GIFs on keys at each frame's own delay.</purpose>
//   <context>Frames are decoded once per (path, size, rotation, dither style); re-registering the same GIF is a no-op so the animation does not restart on every page render.</context>
//   <map>
//     <symbol name="GIFAnimator">Manages decoding and periodic frame streaming of animated GIFs to AKP03 buttons</symbol>
//     <symbol name="GIFAnimator.setAnimation">Register an animated GIF for a specific button index</symbol>
//     <symbol name="GIFAnimator.removeAnimation">Remove animation for a specific button</symbol>
//     <symbol name="GIFAnimator.stopAll">Stop all running animations</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import ImageIO
import CoreGraphics
import HID

/// Manages decoding and periodic frame streaming of animated GIFs to AKP03 buttons.
public class GIFAnimator {
    
    /// Identifies the exact decode that produced a button's frames, so an identical request
    /// can be recognised and skipped.
    private struct AnimationKey: Equatable {
        let path: String
        let resolution: Int
        let rotate: Bool
        /// Frames are dithered when decoded, so a style change must re-decode them.
        let dither: DitherStyle
    }

    private struct AnimatedButton {
        let key: AnimationKey
        let frames: [Data]
        let frameDelays: [TimeInterval]
        var currentFrameIndex: Int = 0
        /// Absolute time at which the next frame is due.
        ///
        /// Deliberately a deadline rather than an accumulator. The previous version added a
        /// fixed 0.05s master tick to a counter and advanced when it passed the frame's delay,
        /// which quantised every frame to a multiple of 50ms: a GIF authored at 0.072s per
        /// frame came out as 50ms, 100ms, 50ms, 100ms... The average rate was right, but the
        /// 2:1 alternation was visible as a stutter.
        var nextFrameDue: Date = .distantPast
    }

    private var activeAnimations: [Int: AnimatedButton] = [:]
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.akp03dock.gifanimator", qos: .userInteractive)

    /// Floor on how soon the timer may be rearmed, so a pathological GIF claiming a 0-second
    /// frame delay can't spin this queue. Individual frame delays are already clamped when
    /// decoded; this is the belt-and-braces version at the scheduling layer.
    private let minimumRearmInterval: TimeInterval = 0.01
    
    public var onFrameReady: ((Int, Data) -> Void)?
    
    public init() {}
    
    deinit {
        stopAll()
    }
    
    /// Register an animated GIF for a specific button index.
    /// - Parameters:
    ///   - path: Absolute path to the GIF file.
    ///   - buttonIndex: The 0-indexed button target.
    ///   - resolution: Target image dimension (e.g. 60 or 96).
    ///   - rotate: Whether frames need a 90° clockwise rotation for the connected device
    ///     model (see `DeviceModel.requiresImageRotation`).
    /// Registering the same GIF again is a **no-op**, which matters more than it looks:
    /// `DockController.renderCurrentPageSync` calls this for every animated button on every
    /// full-page render — and those happen on each OBS state change, page switch, profile
    /// switch and manual refresh. Without this check, a 91-frame GIF was fully re-decoded,
    /// resized and re-encoded every time, and the animation visibly jumped back to its first
    /// frame on each one.
    public func setAnimation(filePath path: String, forButton buttonIndex: Int, resolution: Int = 60, rotate: Bool = false) {
        queue.async { [weak self] in
            guard let self = self else { return }

            let key = AnimationKey(path: path, resolution: resolution, rotate: rotate,
                                   dither: SettingsStore.shared.ditherStyle)
            if self.activeAnimations[buttonIndex]?.key == key {
                self.rescheduleTimer()  // still playing; leave it exactly where it is
                return
            }
            // MUST be `URL(fileURLWithPath:)`, never `URL(string:)`. `URL(string:)` happily
            // accepts a bare POSIX path like "/Users/me/a.gif" and returns a *scheme-less,
            // non-file* URL; `CGImageSourceCreateWithURL` then fails with "passed a URL which
            // has no scheme". The old `URL(string:) ?? URL(fileURLWithPath:)` form therefore
            // never reached the fallback and broke GIF playback for every path.
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path),
                  let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                Log.error("[GIFAnimator] Could not read GIF at \(path)")
                self.activeAnimations.removeValue(forKey: buttonIndex)
                return
            }
            
            let frameCount = CGImageSourceGetCount(imageSource)
            guard frameCount > 1 else {
                self.activeAnimations.removeValue(forKey: buttonIndex)
                return
            }
            
            var frames: [Data] = []
            var delays: [TimeInterval] = []
            
            for index in 0..<frameCount {
                if let cgImage = CGImageSourceCreateImageAtIndex(imageSource, index, nil) {
                    // Aspect fill, NOT the stretching `resizeImage`: this has to match the
                    // policy `ImageRenderer` uses for still images, or pressing a GIF button
                    // snaps the picture to a different geometry for the duration of the press
                    // animation (and non-square GIFs play back squashed).
                    if let filled = try? ImageEncoder.resizeImageAspectFill(cgImage, width: resolution, height: resolution) {
                        // Same dither as still icons, so a GIF key matches its neighbours.
                        let resized = ImageRenderer.dithered(filled, size: resolution)
                        let finalImage: CGImage
                        if rotate, let rotated = try? ImageEncoder.rotateImage90DegreesClockwise(resized) {
                            finalImage = rotated
                        } else {
                            finalImage = resized
                        }
                        if let jpegData = try? ImageEncoder.encodeToJPEG(finalImage, quality: 0.85) {
                            frames.append(jpegData)

                            var delay: TimeInterval = 0.1
                            if let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [String: Any],
                               let gifProps = properties[kCGImagePropertyGIFDictionary as String] as? [String: Any] {
                                if let unclamped = gifProps[kCGImagePropertyGIFUnclampedDelayTime as String] as? TimeInterval, unclamped > 0 {
                                    delay = unclamped
                                } else if let standard = gifProps[kCGImagePropertyGIFDelayTime as String] as? TimeInterval, standard > 0 {
                                    delay = standard
                                }
                            }
                            delays.append(max(0.03, delay))
                        }
                    }
                }
            }
            
            if !frames.isEmpty {
                var animation = AnimatedButton(key: key, frames: frames, frameDelays: delays)
                animation.nextFrameDue = Date()  // show the first frame immediately
                self.activeAnimations[buttonIndex] = animation
                self.rescheduleTimer()
            }
        }
    }
    
    /// Remove animation for a specific button.
    public func removeAnimation(forButton buttonIndex: Int) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.activeAnimations.removeValue(forKey: buttonIndex)
            if self.activeAnimations.isEmpty {
                self.stopTimer()
            } else {
                // The cancelled animation may have owned the earliest deadline the timer was
                // armed for; rearm against whatever is actually next.
                self.rescheduleTimer()
            }
        }
    }
    
    /// Stop all running animations.
    public func stopAll() {
        queue.async { [weak self] in
            self?.activeAnimations.removeAll()
            self?.stopTimer()
        }
    }
    
    // MARK: - Timer Loop

    /// Arms a one-shot timer for the moment the *earliest* pending frame is due, rather than
    /// polling on a fixed tick.
    ///
    /// A fixed tick necessarily quantises every frame to a multiple of the tick, which is what
    /// made playback stutter (see `AnimatedButton.nextFrameDue`). Scheduling to the real
    /// deadline means each frame lands when the GIF says it should, and an idle animator costs
    /// nothing between frames.
    private func rescheduleTimer() {
        timer?.cancel()
        timer = nil

        guard let earliest = activeAnimations.values.map(\.nextFrameDue).min() else { return }

        let delay = max(minimumRearmInterval, earliest.timeIntervalSinceNow)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + delay)
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        let now = Date()

        for (buttonIndex, var anim) in activeAnimations {
            guard now >= anim.nextFrameDue else { continue }

            let frameData = anim.frames[anim.currentFrameIndex]
            let delay = anim.frameDelays[anim.currentFrameIndex]

            // Advance from the deadline, not from `now`, so the animation keeps the GIF's
            // authored cadence instead of drifting later by however late each tick ran...
            var due = anim.nextFrameDue.addingTimeInterval(delay)
            // ...unless we've fallen far enough behind that catching up would mean a burst of
            // frames (app was suspended, device was busy). Then resynchronise to now.
            if due < now { due = now.addingTimeInterval(delay) }
            anim.nextFrameDue = due

            anim.currentFrameIndex = (anim.currentFrameIndex + 1) % anim.frames.count
            activeAnimations[buttonIndex] = anim

            onFrameReady?(buttonIndex, frameData)
        }

        rescheduleTimer()
    }
}
