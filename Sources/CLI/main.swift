// <module id="CLI.main" version="1.0.0" domain="DOM-TOOLING" layer="LAY-CLI">
//   <purpose>akp03-cli: talk to the deck without the app (watch input, set brightness, push images, render sheets).</purpose>
//   <map>
//     <symbol name="AKP03CLI">CLI Proof of Concept for testing AKP03 device communication</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import AppKit
import HID
import Core

/// Measures the true usable screen size by *residual*, which sidesteps every ambiguity the
/// earlier attempts hit (camera angle, rotation, prism/parallax through the button caps).
///
/// Two passes:
///   1. Paint every button with a deliberately oversized solid MAGENTA image, guaranteeing
///      the whole physical screen is covered in a known color.
///   2. Immediately paint a solid WHITE image at a different candidate size per button.
///
/// Whatever magenta still shows through is, by definition, area the candidate size failed to
/// cover. The smallest candidate with zero magenta left is the real size. Run with
/// `--diagnose-size`.
func runSizeDiagnostic(driver: AKP03HIDDriver) {
    print("\n🔬 Screen-size diagnostic (residual method)...")

    let floodSize = 128
    let candidates: [Int] = [76, 80, 84, 88, 92, 96]

    func push(size: Int, color: (r: UInt8, g: UInt8, b: UInt8), text: String, to index: Int) throws {
        let image = try ImageEncoder.createTextImage(
            text: text,
            size: size,
            backgroundColor: color,
            textColor: color // label hidden — we only care about coverage, not legibility
        )
        // Match the real render pipeline's 90° rotation for this device.
        let rotated = try ImageEncoder.rotateImage90DegreesClockwise(image)
        let jpegData = try ImageEncoder.encodeToJPEG(rotated, quality: 0.9)
        try driver.setButtonImage(UInt8(index), jpegData: jpegData)
    }

    print("   Pass 1: flooding all buttons with \(floodSize)x\(floodSize) magenta...")
    for index in 0..<6 {
        do {
            try push(size: floodSize, color: (255, 0, 255), text: "", to: index)
        } catch {
            print("   ❌ Flood of button \(index + 1) failed: \(error)")
        }
    }
    do { try driver.flush() } catch { print("   ❌ Flood flush failed: \(error)") }
    Thread.sleep(forTimeInterval: 1.0)

    print("   Pass 2: overpainting each button with a white square of a candidate size...")
    for (index, size) in candidates.enumerated() {
        do {
            try push(size: size, color: (255, 255, 255), text: "", to: index)
            print("   Button \(index + 1): \(size)x\(size)")
        } catch {
            print("   ❌ Button \(index + 1) failed: \(error)")
        }
    }

    do {
        try driver.flush()
        print("\n✅ Done. Button order: 1=76  2=80  3=84  4=88  5=92  6=96")
        print("   Any MAGENTA still visible = area that size fails to cover.")
        print("   The first button that is fully white is the real screen size.\n")
    } catch {
        print("❌ Flush failed: \(error)")
    }
}

/// Pushes a corner-coded calibration target to every button — unrotated on buttons 1-3,
/// rotated 90° clockwise on buttons 4-6 — so a single photo answers both open questions at
/// once: which rotation (if any) the panel actually wants, and whether the image sits
/// centered in its cell. Run with `--diagnose-align`.
func runAlignmentDiagnostic(driver: AKP03HIDDriver) {
    print("\n🎯 Alignment/rotation diagnostic...")
    let size = 60

    for index in 0..<6 {
        do {
            let image = try ImageEncoder.createAlignmentTestImage(size: size)
            let rotate = index >= 3
            let finalImage = rotate ? try ImageEncoder.rotateImage90DegreesClockwise(image) : image
            // Max quality: 1px calibration lines are exactly what JPEG ringing distorts,
            // and we're measuring single-pixel asymmetry here.
            let jpegData = try ImageEncoder.encodeToJPEG(finalImage, quality: 1.0)
            try driver.setButtonImage(UInt8(index), jpegData: jpegData)
            print("   Button \(index + 1): \(size)x\(size), rotation \(rotate ? "90° CW" : "none")")
        } catch {
            print("   ❌ Button \(index + 1) failed: \(error)")
        }
    }

    do {
        try driver.flush()
        print("\n✅ Done. Buttons 1-3 = NO rotation, buttons 4-6 = 90° clockwise.")
        print("   Source corners: RED=bottom-left GREEN=bottom-right BLUE=top-left YELLOW=top-right")
        print("   • Whichever row shows RED in the BOTTOM-LEFT is the correct rotation.")
        print("   • A white frame visible on all 4 edges = correctly sized and centered;")
        print("     a missing/inset edge shows which way the image is shifted.\n")
    } catch {
        print("❌ Flush failed: \(error)")
    }
}

/// Renders every widget style to a PNG contact sheet, with no hardware involved.
///
/// Widget layout bugs (text colliding with the gauge arc, clipping at small sizes) are
/// otherwise only visible by pushing images to a physical deck and photographing it. This
/// renders at a large size so those problems are obvious on screen. Run with
/// `--render-sheet [path]`.
func runRenderIcon(bundleID: String, path: String) {
    let badge = DockBadgeReader.shared.badge(forBundleIdentifier: bundleID)
    Thread.sleep(forTimeInterval: 0.6)  // let the reader's background refresh land
    print("   badge for \(bundleID): \(DockBadgeReader.shared.badge(forBundleIdentifier: bundleID) ?? badge ?? "none")")
    guard let data = ImageRenderer.render(source: .appIcon(bundleIdentifier: bundleID),
                                          size: 240,
                                          statusColor: NSColor(calibratedWhite: 0.55, alpha: 1)),
          let image = NSImage(data: data),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    else { print("   render failed"); return }
    try? png.write(to: URL(fileURLWithPath: path))
    print("   wrote \(path)")
}

func runRenderSheet(outputPath: String, themeID: String? = nil) {
    // Restore afterwards: a diagnostic must not leave a setting changed behind it, or the
    // next run without `--theme` silently inherits whichever one was previewed last.
    let previousTheme = SettingsStore.shared.deckThemeID
    defer { SettingsStore.shared.deckThemeID = previousTheme }

    if let themeID = themeID {
        SettingsStore.shared.deckThemeID = themeID
        print("   theme: \(ImageRenderer.theme.name)")
    }
    let types: [WidgetType] = WidgetType.allCases
    let cell = 240
    let columns = 3
    let rows = (types.count + columns - 1) / columns

    let sheet = NSImage(size: CGSize(width: cell * columns, height: cell * rows))
    sheet.lockFocus()
    // Match the active theme's widget backdrop so unused cells in the grid don't read as
    // broken renders — and so a light theme doesn't sit on a dark sheet.
    ImageRenderer.theme.widgetBackground.nsColor.setFill()
    NSRect(x: 0, y: 0, width: cell * columns, height: cell * rows).fill()

    for (index, type) in types.enumerated() {
        let pressScale: CGFloat = 1.0
        guard let data = ImageRenderer.render(source: .dynamicWidget(type), size: cell, pressScale: pressScale),
              let image = NSImage(data: data) else {
            print("   ⚠️  \(type.rawValue) failed to render")
            continue
        }
        let column = index % columns
        let row = index / columns
        // NSImage's origin is bottom-left, so invert the row to fill top-down.
        image.draw(in: NSRect(x: column * cell,
                              y: (rows - 1 - row) * cell,
                              width: cell,
                              height: cell))
    }
    sheet.unlockFocus()

    guard let cgImage = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
        print("❌ Could not encode the contact sheet")
        return
    }
    do {
        try png.write(to: URL(fileURLWithPath: outputPath))
        print("✅ Wrote widget contact sheet to \(outputPath)")
    } catch {
        print("❌ Could not write \(outputPath): \(error)")
    }
}

/// Prints every input event as it arrives, showing both the raw action code and how the
/// current mapping interprets it, so the two can be compared against the physical control
/// the user actually touched. Run with `--watch-input`.
///
/// The action-code-to-control mapping in `InputActionCode` is reverse-engineered and has
/// been wrong before (a knob's action firing on a different knob), so this diagnostic is
/// the ground truth for checking it.
func startInputWatch(driver: AKP03HIDDriver) {
    print("\n👂 Input watch active.")
    print("   Turn or press ONE control at a time, noting which physical control you touched.")
    print("   Layout: one large knob, and two smaller knobs below it (left and right).\n")

    let startedAt = Date()
    driver.onRawActionCode = { code in
        // Timestamps are the whole point: they distinguish a duplicated report (two events
        // milliseconds apart) from a genuine press/release pair (two events separated by
        // however long the user held the control).
        let elapsed = String(format: "%7.3fs", Date().timeIntervalSince(startedAt))
        // Synthesize a minimal report so the real parser interprets the code, rather than
        // duplicating its switch here and risking the two drifting apart.
        var probe = [UInt8](repeating: 0, count: 10)
        probe[0] = 1
        probe[9] = code
        let interpretation = AKP03Protocol.parseInputReport(probe)
            .map { "\($0)" } ?? "UNMAPPED — this code is currently ignored"
        print("   [\(elapsed)] raw 0x\(String(format: "%02X", code))  ->  \(interpretation)")
    }
}

/// CLI Proof of Concept for testing AKP03 device communication.
///
/// This tool connects to an AJAZZ AKP03 device and provides basic
/// interactive testing of all device capabilities.
@main
struct AKP03CLI {
    static func main() {
        setbuf(stdout, nil)

        // Commands for the running app, over its control socket: no device access here.
        let controlCommands = ["status", "press", "set-text", "set-image", "clear", "page", "help"]
        if let first = CommandLine.arguments.dropFirst().first, controlCommands.contains(first) {
            var words = Array(CommandLine.arguments.dropFirst())
            // A relative image path means relative to where the script runs, not to the app.
            if first == "set-image", words.count > 2 {
                words[2] = URL(fileURLWithPath: words[2...].joined(separator: " ")).standardizedFileURL.path
                words = Array(words[0...2])
            }
            do {
                let reply = try ControlClient.send(words.joined(separator: " "))
                print(reply)
                exit(reply.hasPrefix("ok") ? 0 : 1)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(2)
            }
        }

        // Handled before touching the device: this diagnostic renders images only and must
        // work with no deck attached.
        if let i = CommandLine.arguments.firstIndex(of: "--render-icon"),
           CommandLine.arguments.count > i + 2 {
            runRenderIcon(bundleID: CommandLine.arguments[i + 1], path: CommandLine.arguments[i + 2])
            return
        }

        if let flagIndex = CommandLine.arguments.firstIndex(of: "--render-sheet") {
            let path = CommandLine.arguments.count > flagIndex + 1
                ? CommandLine.arguments[flagIndex + 1]
                : "widgets.png"
            // Optional second argument selects a theme, so every palette can be eyeballed
            // without changing the app's own setting by hand.
            let themeIndex = CommandLine.arguments.firstIndex(of: "--theme").map { $0 + 1 }
            let themeID = themeIndex.flatMap { CommandLine.arguments.indices.contains($0) ? CommandLine.arguments[$0] : nil }
            runRenderSheet(outputPath: path, themeID: themeID)
            return
        }

        print("""
        ╔══════════════════════════════════════════╗
        ║     AKP03 Dock — CLI Proof of Concept    ║
        ║         AJAZZ AKP03 HID Driver Test      ║
        ╚══════════════════════════════════════════╝
        """)
        
        let driver = AKP03HIDDriver()
        
        var connectedToVendorInterface = false
        
        // Set up event handlers
        driver.onDeviceConnected = { model in
            print("✅ Device connected: \(model)")
            if !connectedToVendorInterface {
                connectedToVendorInterface = true
            }
            
            // Initialize device
            do {
                print("   Found device! Initializing...")
                // Set mode first (some AKP03 devices require this)
                try? driver.setMode(1)
                Thread.sleep(forTimeInterval: 0.5)
                
                try driver.initialize()
                Thread.sleep(forTimeInterval: 0.5)
                print("   Initialized successfully")
                
                // Set brightness
                try driver.setBrightness(80)
                print("   Brightness set to 80%")
                
                // Clear screen first (required for V3 firmware)
                print("   Clearing screen...")
                try driver.clearAllButtons()
                try driver.flush()
                Thread.sleep(forTimeInterval: 0.5)

                print("   Screen cleared!")

                if CommandLine.arguments.contains("--watch-input") {
                    startInputWatch(driver: driver)
                }

                if CommandLine.arguments.contains("--diagnose-align") {
                    runAlignmentDiagnostic(driver: driver)
                }

                if CommandLine.arguments.contains("--diagnose-size") {
                    runSizeDiagnostic(driver: driver)
                }

            } catch {
                print("❌ Initialization error: \(error)")
            }
        }
        
        driver.onDeviceDisconnected = {
            print("⚠️  Device disconnected")
        }
        
        // In `--watch-input` mode the raw handler already prints every event with more
        // detail; this generic printer would just duplicate each line.
        driver.onEvent = { event in
            guard !CommandLine.arguments.contains("--watch-input") else { return }
            switch event {
            case .buttonDown(let id):
                print("🔘 Button \(id) pressed")
            case .buttonUp(let id):
                print("🔘 Button \(id) released")
            case .buttonLongPress(let id):
                print("🔘 Button \(id) long-pressed")
            case .encoderRotate(let id, let direction):
                let arrow = direction == .clockwise ? "→" : "←"
                print("🔄 Encoder \(id) \(arrow)")
            case .encoderPress(let id):
                print("🔄 Encoder \(id) pressed")
            case .encoderRelease(let id):
                print("🔄 Encoder \(id) released")
            }
        }
        
        // Start the HID manager
        print("🔍 Scanning for AKP03 devices...")
        print("   Press Ctrl+C to quit\n")
        driver.start()
        
        // Keep the run loop alive
        RunLoop.current.run()
    }
}
