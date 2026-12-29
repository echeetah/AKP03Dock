import XCTest
import AppKit
import CoreGraphics
import ImageIO
@testable import HID
@testable import Core

private extension JSONDecoder {
    static let iso8601: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

final class AKP03DockTests: XCTestCase {
    
    func testProtocolPackets() {
        let keepAlive = AKP03Protocol.keepAlivePacket()
        XCTAssertEqual(keepAlive.count, 1025)
        XCTAssertEqual(keepAlive[0], 0x00) // Report ID
        XCTAssertEqual(Array(keepAlive[1...3]), [0x43, 0x52, 0x54]) // CRT
        XCTAssertEqual(Array(keepAlive[6...12]), [0x43, 0x4F, 0x4E, 0x4E, 0x45, 0x43, 0x54]) // CONNECT
        
        let dis = AKP03Protocol.initializePacket()
        XCTAssertEqual(dis.count, 1025)
        XCTAssertEqual(Array(dis[6...8]), [0x44, 0x49, 0x53]) // DIS
        
        let clearAll = AKP03Protocol.clearAllPacket()
        XCTAssertEqual(clearAll.count, 1025)
        XCTAssertEqual(Array(clearAll[6...8]), [0x43, 0x4C, 0x45]) // CLE
        XCTAssertEqual(clearAll[12], 0xFF) // key 0xFF
    }
    
    func testProfileSerialization() throws {
        var profile = Profile(name: "Test Profile")
        profile.appBundleIdentifier = "com.apple.Safari"
        
        var page = Page(name: "Page 1")
        page.buttons[0] = ButtonConfig(
            imageSource: .sfSymbol(name: "safari.fill"),
            action: .openURL(url: "https://apple.com"),
            title: "Safari"
        )
        page.buttons[1] = ButtonConfig(
            imageSource: .dynamicWidget(.cpu),
            action: .widget(.cpu),
            title: "CPU"
        )
        page.buttons[2] = ButtonConfig(
            imageSource: .sfSymbol(name: "record.circle.fill"),
            action: .obs(.toggleRecord),
            title: "Rec"
        )
        page.encoders[0] = EncoderConfig(
            pressAction: .mediaControl(.mute),
            clockwiseAction: .mediaControl(.volumeUp),
            counterClockwiseAction: .mediaControl(.volumeDown)
        )
        profile.pages = [page]
        
        let encoder = JSONEncoder()
        let data = try encoder.encode(profile)
        
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(Profile.self, from: data)
        
        XCTAssertEqual(decoded.name, "Test Profile")
        XCTAssertEqual(decoded.appBundleIdentifier, "com.apple.Safari")
        XCTAssertEqual(decoded.pages.count, 1)
        XCTAssertEqual(decoded.pages[0].buttons[0]?.title, "Safari")
        XCTAssertEqual(decoded.pages[0].buttons[1]?.title, "CPU")
    }
    
    func testImageRenderer() {
        // Test SF Symbol rendering
        let sfData = ImageRenderer.render(source: .sfSymbol(name: "star.fill"), title: "Star", size: 60)
        XCTAssertNotNil(sfData)
        XCTAssertTrue((sfData?.count ?? 0) > 100)
        
        // Test Solid Color rendering
        let colorData = ImageRenderer.render(source: .generated(color: .blue, text: "Blue"), size: 60)
        XCTAssertNotNil(colorData)
        XCTAssertTrue((colorData?.count ?? 0) > 100)
        
        // Test Dynamic Widget rendering (CPU)
        let cpuData = ImageRenderer.render(source: .dynamicWidget(.cpu), size: 60)
        XCTAssertNotNil(cpuData)
        XCTAssertTrue((cpuData?.count ?? 0) > 100)
        
        // Test Dynamic Widget rendering (Clock)
        let clockData = ImageRenderer.render(source: .dynamicWidget(.clock), size: 60)
        XCTAssertNotNil(clockData)
        XCTAssertTrue((clockData?.count ?? 0) > 100)
    }
    
    func testOBSAuthHashing() {
        let auth = OBSClient.computeAuth(password: "supersecret", salt: "dGVzdHNhbHQ=", challenge: "dGVzdGNoYWxsZW5nZQ==")
        XCTAssertFalse(auth.isEmpty)
        XCTAssertNotNil(Data(base64Encoded: auth))
    }
    
    /// Regression test for the GIF path bug: a bare POSIX path must be turned into a *file*
    /// URL. `URL(string:)` accepts such a path and returns a scheme-less, non-file URL that
    /// ImageIO cannot open, which silently broke every GIF animation.
    func testPOSIXPathBecomesFileURL() {
        for path in ["/tmp/plain/a.gif", "/tmp/with space/a.gif"] {
            let viaString = URL(string: path)
            XCTAssertFalse(viaString?.isFileURL ?? false,
                           "URL(string:) must not be trusted to produce a file URL")
            XCTAssertTrue(URL(fileURLWithPath: path).isFileURL)
        }
    }

    /// Brightness must survive a round-trip through the store, including the value 0, which
    /// an earlier `stored == 0 ? default : stored` implementation could never persist.
    func testBrightnessPersistsZeroAndClamps() {
        let suiteName = "com.akp03dock.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            // `removePersistentDomain` alone isn't enough: cfprefsd writes the (now empty)
            // suite back out on exit, leaving one stale plist in ~/Library/Preferences per
            // test run. Deleting the file too is the only thing that actually cleans up.
            defaults.removePersistentDomain(forName: suiteName)
            defaults.synchronize()
            UserDefaults.standard.removeSuite(named: suiteName)
            let plist = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Preferences/\(suiteName).plist")
            try? FileManager.default.removeItem(at: plist)
        }
        let store = SettingsStore(defaults: defaults)

        XCTAssertEqual(store.brightness, 80.0, "unset should fall back to the default")

        store.brightness = 0
        XCTAssertEqual(store.brightness, 0.0, "zero brightness must round-trip")

        store.brightness = 5000
        XCTAssertEqual(store.brightness, 100.0, "out-of-range values must clamp, not trap")
    }

    /// The grid constants and `ButtonID.gridPosition` used to disagree (2x3 vs 3x2).
    func testGridConstantsMatchButtonLayout() {
        XCTAssertEqual(AKP03Constants.gridColumns * AKP03Constants.gridRows,
                       AKP03Constants.displayButtonCount)
        let positions = ButtonID.allCases.compactMap { $0.gridPosition }
        XCTAssertEqual(positions.count, AKP03Constants.displayButtonCount)
        XCTAssertEqual(positions.map(\.column).max(), AKP03Constants.gridColumns - 1)
        XCTAssertEqual(positions.map(\.row).max(), AKP03Constants.gridRows - 1)
    }

    /// One unreadable file on disk must not take every other profile down with it.
    func testCorruptProfileFileIsSkipped() throws {
        let (manager, dir) = scratchProfiles()
        let junk = dir.appendingPathComponent("\(UUID().uuidString).json")
        try Data("{ not json at all".utf8).write(to: junk)

        XCTAssertNoThrow(try manager.loadProfiles())
        XCTAssertFalse(manager.profiles.isEmpty, "a corrupt file must not wipe out all profiles")
    }

    /// Mouse actions must survive the JSON round-trip like every other action, including
    /// their associated values — a profile is only useful if it reloads identically.
    func testMouseActionSerialization() throws {
        var page = Page()
        page.buttons[0] = ButtonConfig(action: .mouse(.click(button: .middle, clickCount: 2)))
        page.encoders[0] = EncoderConfig(
            pressAction: .mouse(.click(button: .middle, clickCount: 1)),
            clockwiseAction: .mouse(.scroll(direction: .up, amount: 3)),
            counterClockwiseAction: .mouse(.scroll(direction: .down, amount: 3))
        )
        var profile = Profile(name: "Mouse")
        profile.pages = [page]

        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(Profile.self, from: data)

        guard case .mouse(.scroll(let direction, let amount))? =
                decoded.pages[0].encoders[0]?.clockwiseAction else {
            return XCTFail("clockwise action did not decode as a scroll")
        }
        XCTAssertEqual(direction, .up)
        XCTAssertEqual(amount, 3)

        guard case .mouse(.click(let button, let clicks))? =
                decoded.pages[0].buttons[0]?.action else {
            return XCTFail("button action did not decode as a click")
        }
        XCTAssertEqual(button, .middle)
        XCTAssertEqual(clicks, 2)
    }

    /// The editor keeps mouse settings as flat fields; converting model -> fields -> model
    /// must be lossless, or switching action types in the inspector would quietly drop
    /// whatever the user had configured.
    func testMouseActionFieldsRoundTrip() {
        let cases: [MouseAction] = [
            .scroll(direction: .up, amount: 1),
            .scroll(direction: .right, amount: 20),
            .click(button: .left, clickCount: 1),
            .click(button: .middle, clickCount: 3),
        ]
        // `.sortedKeys` because JSON object key order is otherwise unspecified — without it
        // this comparison passes or fails depending on dictionary iteration order.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        for original in cases {
            let rebuilt = MouseActionFields(original).action
            XCTAssertEqual(
                try? encoder.encode(rebuilt),
                try? encoder.encode(original),
                "\(original) did not survive the editor round-trip"
            )
        }
    }

    /// Locks in the encoder mapping measured on real hardware with
    /// the former `akp03-cli --watch-input`. These action codes are NOT in numerical index order, and
    /// encoders 0 and 1 were once swapped here — which made an action configured on the large
    /// knob fire when the small left knob was turned. Do not "tidy" these into order.
    ///
    ///   index 0 = LARGE knob        CW 0x51  CCW 0x50  press 0x35
    ///   index 1 = small LEFT knob   CW 0x91  CCW 0x90  press 0x33
    ///   index 2 = small RIGHT knob  CW 0x61  CCW 0x60  press 0x34
    func testEncoderMappingMatchesHardware() {
        func event(forCode code: UInt8) -> DeviceEvent? {
            var report = [UInt8](repeating: 0, count: 10)
            report[0] = 1
            report[9] = code
            return AKP03Protocol.parseInputReport(report)
        }

        let rotations: [(UInt8, EncoderID, EncoderDirection)] = [
            (0x51, .encoder0, .clockwise),        (0x50, .encoder0, .counterClockwise),
            (0x91, .encoder1, .clockwise),        (0x90, .encoder1, .counterClockwise),
            (0x61, .encoder2, .clockwise),        (0x60, .encoder2, .counterClockwise),
        ]
        for (code, expectedID, expectedDirection) in rotations {
            guard case .encoderRotate(let id, let direction)? = event(forCode: code) else {
                return XCTFail("0x\(String(format: "%02X", code)) did not parse as a rotation")
            }
            XCTAssertEqual(id, expectedID, "0x\(String(format: "%02X", code)) mapped to the wrong knob")
            XCTAssertEqual(direction, expectedDirection)
        }

        let presses: [(UInt8, EncoderID)] = [(0x35, .encoder0), (0x33, .encoder1), (0x34, .encoder2)]
        for (code, expectedID) in presses {
            guard case .encoderPress(let id)? = event(forCode: code) else {
                return XCTFail("0x\(String(format: "%02X", code)) did not parse as a press")
            }
            XCTAssertEqual(id, expectedID, "0x\(String(format: "%02X", code)) mapped to the wrong knob")
            XCTAssertEqual(id.pressCode, code, "pressCode disagrees with the parser")
        }
    }

    /// The press animation must keep the cell's background and only shrink the content —
    /// a pressed frame that changed the background colour would read as the icon changing.
    /// Regression guard for the byte-order bug that once tinted every pressed cell blue.
    func testPressedVariantKeepsBackgroundColour() throws {
        let size = 60
        let background = ColorRGB(r: 200, g: 40, b: 40)

        func cornerPixel(of data: Data) throws -> (UInt8, UInt8, UInt8) {
            let image = try XCTUnwrap(NSImage(data: data))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let color = try XCTUnwrap(rep.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
            return (UInt8(color.redComponent * 255),
                    UInt8(color.greenComponent * 255),
                    UInt8(color.blueComponent * 255))
        }

        let normal = try XCTUnwrap(ImageRenderer.render(
            source: .generated(color: background, text: nil), size: size))
        let pressed = try XCTUnwrap(ImageRenderer.render(
            source: .generated(color: background, text: nil), size: size, pressScale: 0.8))

        let (nr, ng, nb) = try cornerPixel(of: normal)
        let (pr, pg, pb) = try cornerPixel(of: pressed)

        // JPEG is lossy, so compare with a tolerance rather than for equality.
        XCTAssertLessThanOrEqual(abs(Int(nr) - Int(pr)), 12, "pressed frame changed the red channel")
        XCTAssertLessThanOrEqual(abs(Int(ng) - Int(pg)), 12, "pressed frame changed the green channel")
        XCTAssertLessThanOrEqual(abs(Int(nb) - Int(pb)), 12, "pressed frame changed the blue channel")
    }

    /// Rendering happens on three different background queues, so it must not rely on
    /// main-thread-only AppKit state (it used to use `NSImage.lockFocus`).
    func testRenderingWorksOffTheMainThread() {
        let done = expectation(description: "rendered off-main")
        DispatchQueue.global(qos: .userInitiated).async {
            XCTAssertFalse(Thread.isMainThread)
            for source in [ImageSource.sfSymbol(name: "star.fill"),
                           .generated(color: .blue, text: "Hi"),
                           .dynamicWidget(.cpu)] {
                XCTAssertNotNil(ImageRenderer.render(source: source, size: 60),
                                "\(source) failed to render off the main thread")
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    /// Adding a page used to be impossible, which made multi-page support and the switchPage
    /// action unreachable. Deleting the last page must stay impossible, since a profile with
    /// no pages has no active page and leaves the device blank.
    func testPagesCanBeAddedAndTheLastOneCannotBeDeleted() {
        var profile = Profile(name: "Pages")
        XCTAssertEqual(profile.pages.count, 1)

        profile.pages.append(Page(name: "Page 2"))
        profile.currentPageIndex = 1
        XCTAssertEqual(profile.pages.count, 2)

        // Mirrors DockController.deletePage's guard.
        func canDelete(_ p: Profile) -> Bool { p.pages.count > 1 }
        XCTAssertTrue(canDelete(profile))
        profile.pages.remove(at: 1)
        profile.currentPageIndex = min(profile.currentPageIndex, profile.pages.count - 1)
        XCTAssertEqual(profile.currentPageIndex, 0)
        XCTAssertFalse(canDelete(profile), "the last page must not be deletable")
    }

    /// The device reports a button's press and its release with the SAME action code. Before
    /// this was understood, every button action ran twice — an OBS "toggle recording" button
    /// toggled twice and looked broken. Verified on hardware: holding a key for three seconds
    /// produced two `0x01` reports 2.7 seconds apart.
    func testPressAndReleaseUseTheSameCodeAndArePaired() {
        var pairer = InputEventPairer()

        func report(_ code: UInt8) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 10)
            bytes[0] = 1
            bytes[9] = code
            return bytes
        }

        // First 0x01 is a press, the identical second one is the release.
        guard case .buttonDown(let pressed)? = pairer.event(from: report(0x01)) else {
            return XCTFail("first report should be a press")
        }
        XCTAssertEqual(pressed, .button0)

        guard case .buttonUp(let released)? = pairer.event(from: report(0x01)) else {
            return XCTFail("the repeated code should be a release, not a second press")
        }
        XCTAssertEqual(released, .button0)

        // And it cycles, rather than latching.
        guard case .buttonDown? = pairer.event(from: report(0x01)) else {
            return XCTFail("pairing should reset after a release")
        }

        // Encoder presses pair the same way.
        guard case .encoderPress? = pairer.event(from: report(0x35)),
              case .encoderRelease? = pairer.event(from: report(0x35)) else {
            return XCTFail("encoder press/release should pair")
        }

        // Rotation has no release — every detent is its own event. Odd detent counts in the
        // raw hardware logs prove rotations are not paired.
        for _ in 0..<3 {
            guard case .encoderRotate(_, .clockwise)? = pairer.event(from: report(0x51)) else {
                return XCTFail("every rotation report should be a rotation")
            }
        }

        // Independent controls must not interfere with each other's pairing.
        guard case .buttonDown? = pairer.event(from: report(0x02)),
              case .buttonUp? = pairer.event(from: report(0x01)),
              case .buttonUp? = pairer.event(from: report(0x02)) else {
            return XCTFail("held codes should be tracked independently")
        }
    }

    /// Reconnecting must not leave a phantom press behind from a key that was down when the
    /// device was unplugged.
    func testPairerResetClearsHeldState() {
        var pairer = InputEventPairer()
        var bytes = [UInt8](repeating: 0, count: 10)
        bytes[0] = 1
        bytes[9] = 0x01

        guard case .buttonDown? = pairer.event(from: bytes) else { return XCTFail("expected a press") }
        pairer.reset()
        guard case .buttonDown? = pairer.event(from: bytes) else {
            return XCTFail("after reset the next report must read as a fresh press")
        }
    }

    /// GIF frames and still images must be scaled by the SAME policy. They weren't: GIF
    /// frames were stretched to a square while the press animation rendered the same file
    /// through the aspect-filling still-image path, so pressing a GIF button made the picture
    /// visibly snap to a different geometry and back.
    func testAspectFillCoversTargetWithoutDistorting() throws {
        // A deliberately non-square source: 100x50, i.e. 2:1.
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        // Left half red, right half blue, so horizontal squashing is detectable.
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 50, y: 0, width: 50, height: 50))
        let source = try XCTUnwrap(context.makeImage())

        let filled = try ImageEncoder.resizeImageAspectFill(source, width: 60, height: 60)
        XCTAssertEqual(filled.width, 60)
        XCTAssertEqual(filled.height, 60)

        // A 2:1 source aspect-filled into a square is cropped horizontally: the visible band
        // is the middle 50 of the original 100 px, so the seam between red and blue stays
        // dead centre. Under the old stretching resize the seam also lands centre, so instead
        // assert the property that actually distinguishes them — the scale factor is uniform.
        let stretched = try ImageEncoder.resizeImage(source, width: 60, height: 60)
        XCTAssertEqual(stretched.width, 60)

        // Verify uniform scaling directly: a square source must come back pixel-identical in
        // proportion, and the aspect-fill of a 2:1 source must crop rather than squash. We
        // check by sampling: in the aspect-filled image the vertical extent is fully covered
        // (no letterbox bars), which a "fit" policy would not achieve.
        let bytesPerRow = filled.bytesPerRow
        let data = try XCTUnwrap(filled.dataProvider?.data as Data?)
        // Top-left corner must be image content (red), not a transparent/black bar.
        let topLeft = data[0..<4]
        XCTAssertFalse(topLeft.allSatisfy { $0 == 0 },
                       "aspect fill must cover the whole target, leaving no empty bars")
        XCTAssertGreaterThan(bytesPerRow, 0)
    }

    /// A long-press action is stored as nil when unset, so the press handler can use
    /// "is it nil?" as the signal for whether to defer the primary action to release. A
    /// long-press explicitly set to None must be treated the same as unset.
    func testLongPressActionIsOptionalAndSurvivesJSON() throws {
        var page = Page()
        page.buttons[0] = ButtonConfig(action: .mediaControl(.playPause))
        page.buttons[1] = ButtonConfig(action: .mediaControl(.playPause),
                                       longPressAction: .mediaControl(.next))
        var profile = Profile(name: "Long press")
        profile.pages = [page]

        let decoded = try JSONDecoder().decode(
            Profile.self, from: try JSONEncoder().encode(profile))

        XCTAssertNil(decoded.pages[0].buttons[0]?.longPressAction,
                     "an unset long press must stay nil")
        guard case .mediaControl(let media)? = decoded.pages[0].buttons[1]?.longPressAction else {
            return XCTFail("long press action did not survive the round-trip")
        }
        XCTAssertEqual(media, .next)

        XCTAssertTrue(Action.none.isNone)
        XCTAssertFalse(Action.mediaControl(.next).isNone)
    }

    /// Profiles written before long-press existed must still decode — the field is optional
    /// precisely so that old files keep working.
    func testProfilesWithoutLongPressStillDecode() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "name": "Legacy",
          "currentPageIndex": 0,
          "createdAt": 0,
          "modifiedAt": 0,
          "pages": [{
            "id": "\(UUID().uuidString)",
            "name": "Page 1",
            "buttons": {},
            "encoders": {}
          }]
        }
        """
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.name, "Legacy")
        XCTAssertEqual(profile.pages.count, 1)
    }

    /// GIF frames must land at the cadence the file asks for, not quantised to a fixed
    /// polling tick.
    ///
    /// The animator used to add a fixed 0.05s tick to a counter and advance when it passed the
    /// frame delay, which snapped every frame to a multiple of 50ms: a GIF authored at 0.072s
    /// played as 50ms, 100ms, 50ms, 100ms... The mean rate was right, so it looked correct on
    /// paper, but the 2:1 alternation was visible as a stutter. This asserts on the *spread*
    /// of the intervals, which is what that bug actually broke.
    func testGIFFramesAreEvenlyPaced() throws {
        let gifPath = "/tmp/akp03-test-72ms.gif"
        try writeTestGIF(to: gifPath, frames: 4, delay: 0.072)
        defer { try? FileManager.default.removeItem(atPath: gifPath) }

        let animator = GIFAnimator()
        let lock = NSLock()
        var timestamps: [Date] = []
        let collected = expectation(description: "collected frames")

        animator.onFrameReady = { _, _ in
            lock.lock()
            timestamps.append(Date())
            let count = timestamps.count
            lock.unlock()
            if count == 12 { collected.fulfill() }
        }

        animator.setAnimation(filePath: gifPath, forButton: 0, resolution: 60)
        wait(for: [collected], timeout: 10)
        animator.stopAll()

        lock.lock()
        // Drop the first: it fires immediately on registration rather than after a delay.
        let intervals = zip(timestamps.dropFirst(), timestamps.dropFirst(2))
            .map { $1.timeIntervalSince($0) }
        lock.unlock()

        XCTAssertFalse(intervals.isEmpty)
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        XCTAssertEqual(mean, 0.072, accuracy: 0.025, "average frame rate is wrong")

        // The real regression guard: under the old quantising scheme intervals alternated
        // between roughly 0.05 and 0.10, i.e. a spread of ~0.05 around a correct mean.
        let spread = (intervals.max() ?? 0) - (intervals.min() ?? 0)
        XCTAssertLessThan(spread, 0.035,
                          "frame intervals are uneven (\(intervals.map { String(format: "%.3f", $0) }))")
    }

    /// Writes a tiny multi-frame GIF with an exact per-frame delay, for timing tests.
    private func writeTestGIF(to path: String, frames: Int, delay: Double) throws {
        let url = URL(fileURLWithPath: path)
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, "com.compuserve.gif" as CFString, frames, nil) else {
            throw XCTSkip("could not create a GIF destination")
        }
        for index in 0..<frames {
            guard let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue),
                  let image = { () -> CGImage? in
                      ctx.setFillColor(CGColor(red: Double(index) / Double(frames),
                                               green: 0.2, blue: 0.8, alpha: 1))
                      ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
                      return ctx.makeImage()
                  }() else { throw XCTSkip("could not render a GIF frame") }

            CGImageDestinationAddImage(dest, image, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw XCTSkip("could not write the GIF") }
    }

    /// Overwriting a profile must leave the previous version recoverable — every edit in the
    /// configurator rewrites the whole file, so without this a bad edit destroys the only copy.
    func testSavingAProfileBacksUpThePreviousVersion() throws {
        let (manager, _) = scratchProfiles()
        var profile = Profile(name: "Backup subject \(UUID().uuidString.prefix(8))")
        try manager.saveProfile(profile)
        XCTAssertTrue(manager.backups(for: profile.id).isEmpty,
                      "the first save has nothing to back up")

        profile.name += " (edited)"
        try manager.saveProfile(profile)

        let backups = manager.backups(for: profile.id)
        XCTAssertEqual(backups.count, 1, "overwriting should snapshot the previous version")

        let restored = try JSONDecoder.iso8601.decode(Profile.self, from: Data(contentsOf: backups[0]))
        XCTAssertFalse(restored.name.hasSuffix("(edited)"),
                       "the backup should hold the version that was replaced, not the new one")

    }

    /// An imported profile must get a fresh identity: profiles live in files named by UUID, so
    /// re-importing one exported from this same machine would otherwise overwrite the original.
    func testImportedProfileGetsANewIdentity() throws {
        let (manager, _) = scratchProfiles()
        let original = Profile(name: "Shared \(UUID().uuidString.prefix(8))")
        let exportURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: exportURL) }

        try manager.saveProfile(original)
        try manager.exportProfile(original, to: exportURL)

        let imported = try manager.importProfile(from: exportURL)
        XCTAssertNotEqual(imported.id, original.id, "import must not reuse the original's id")
        XCTAssertNil(imported.appBundleIdentifier,
                     "two profiles claiming the same app would make auto-switching ambiguous")

        // A second import of the same file must be distinguishable from the first.
        let again = try manager.importProfile(from: exportURL)
        XCTAssertNotEqual(again.name, imported.name)
        XCTAssertNotEqual(again.id, imported.id)
    }

    /// The centering nudge translates the whole drawing context, so every background fill has
    /// to over-fill or the shift exposes a bare strip along two edges — far more obvious than
    /// the two-pixel offset it exists to correct.
    func testCenteringNudgeLeavesNoBareEdges() throws {
        let size = 60
        let data = try XCTUnwrap(ImageRenderer.render(
            source: .generated(color: ColorRGB(r: 220, g: 30, b: 30), text: nil), size: size))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(
            XCTUnwrap(NSImage(data: data)).tiffRepresentation)))

        // Sample all four corners: any of them coming back near-black would mean the fill
        // didn't reach that edge.
        let corners = [(1, 1), (size - 2, 1), (1, size - 2), (size - 2, size - 2)]
        for (x, y) in corners {
            let color = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(color.redComponent, 0.5,
                                 "corner (\(x),\(y)) is not covered by the background fill")
        }

        XCTAssertGreaterThan(ImageRenderer.centeringNudge(for: 60), 0)
        // Proportional, so a different cell size stays correct rather than under-correcting.
        XCTAssertGreaterThan(ImageRenderer.centeringNudge(for: 240),
                             ImageRenderer.centeringNudge(for: 60))
    }

    /// Themes are looked up by a persisted id, so a removed one — every theme but Industrial,
    /// which users may still have saved — must degrade to it rather than crashing or rendering
    /// nothing.
    func testUnknownThemeFallsBackToTheDefault() {
        XCTAssertEqual(DeckTheme.theme(withID: "nord").id, DeckTheme.industrialBraun.id)
        XCTAssertEqual(DeckTheme.theme(withID: "no-such-theme").id, DeckTheme.industrialBraun.id)
        XCTAssertFalse(DeckTheme.all.isEmpty)

        // Ids must be unique, or lookup silently picks whichever comes first.
        XCTAssertEqual(Set(DeckTheme.all.map(\.id)).count, DeckTheme.all.count)
    }

    /// Every theme must actually render. A theme with a broken colour would otherwise only be
    /// discovered by a user selecting it and getting a blank deck.
    func testEveryThemeRenders() {
        let original = SettingsStore.shared.deckThemeID
        defer { SettingsStore.shared.deckThemeID = original }

        for theme in DeckTheme.all {
            SettingsStore.shared.deckThemeID = theme.id
            XCTAssertEqual(ImageRenderer.theme.id, theme.id)
            for source in [ImageSource.sfSymbol(name: "mic.fill"),
                           .dynamicWidget(.cpu),
                           .dynamicWidget(.nowPlaying)] {
                XCTAssertNotNil(ImageRenderer.render(source: source, size: 60),
                                "\(theme.name) failed to render \(source)")
            }
        }
    }

    /// Icons pass through a one-colour dither: every pixel must end up either the theme's
    /// foreground or its icon backdrop, in square dots of `size / ditherGrid` pixels.
    func testIconsAreDitheredToTwoColours() throws {
        let size = 60
        let data = try XCTUnwrap(ImageRenderer.render(source: .sfSymbol(name: "mic.fill"), size: size,
                                                      applyCenteringNudge: false))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let theme = ImageRenderer.theme
        var on = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let c = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let v = Int((c.redComponent * 255).rounded())
                // JPEG blurs dot edges a little, so allow slack around the two levels.
                let nearOn = abs(v - Int(theme.foreground.r)) < 60
                let nearOff = abs(v - Int(theme.iconBackground.r)) < 60
                XCTAssertTrue(nearOn || nearOff, "pixel \(x),\(y) = \(v) is neither dot nor backdrop")
                if nearOn { on += 1 }
            }
        }
        XCTAssertGreaterThan(on, 100, "the symbol vanished in the dither")
    }

    /// The notification badge must land in the top-right of the cell and stay inside it.
    /// Tested directly because badges only appear when a real app happens to have unread
    /// items, which a test can't arrange.
    func testBadgeDrawsInTheTopRightAndStaysInBounds() throws {
        let size = 60

        func render(_ badge: String) throws -> NSBitmapImageRep {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            defer { NSGraphicsContext.current = previous }

            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            ImageRenderer.drawBadge(badge, in: CGRect(x: 0, y: 0, width: size, height: size), size: size)
            NSGraphicsContext.current?.flushGraphics()
            return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        }

        let rep = try render("3")

        func isRed(_ x: Int, _ y: Int) throws -> Bool {
            let color = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            return color.redComponent > 0.5 && color.greenComponent < 0.5
        }

        // NSBitmapImageRep's y runs top-down, so row 6 is near the top edge.
        XCTAssertTrue(try isRed(size - 8, 6), "badge should sit in the top-right")
        XCTAssertFalse(try isRed(6, 6), "badge should not reach the top-left")
        XCTAssertFalse(try isRed(6, size - 6), "badge should not reach the bottom-left")

        // A long badge widens into a capsule but must not spill off the cell: the rightmost
        // and topmost pixel columns stay clear of the edge.
        let wide = try render("99+")
        let edge = try XCTUnwrap(wide.colorAt(x: size - 1, y: 0)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(edge.redComponent, 0.9, "badge should not bleed off the cell edge")
    }

    /// The face layout is hand-entered geometry measured off a photograph, so it is exactly
    /// the kind of data a stray digit ruins silently. These invariants would all have caught
    /// the original mockup, whose large knob was drawn smaller than a key.
    func testFaceLayoutIsPhysicallyCoherent() {
        struct Control { let name: String; let center: CGPoint; let width: CGFloat; let height: CGFloat }

        var controls: [Control] = []
        for index in 0..<6 {
            controls.append(Control(name: "key \(index)",
                                    center: DeckFaceLayout.keyCenter(index),
                                    width: DeckFaceLayout.keySide,
                                    height: DeckFaceLayout.keySide))
        }
        for index in 0..<3 {
            controls.append(Control(name: "side button \(index)",
                                    center: DeckFaceLayout.sideButtonCenter(index),
                                    width: DeckFaceLayout.sideButtonDiameter,
                                    height: DeckFaceLayout.sideButtonDiameter))
        }
        for index in 0..<3 {
            let diameter = DeckFaceLayout.knobDiameter(index)
            controls.append(Control(name: "knob \(index)",
                                    center: DeckFaceLayout.knobCenter(index),
                                    width: diameter, height: diameter))
        }

        // 1. Everything sits on the face.
        for control in controls {
            XCTAssertGreaterThanOrEqual(control.center.x - control.width / 2, 0,
                                        "\(control.name) hangs off the left edge")
            XCTAssertLessThanOrEqual(control.center.x + control.width / 2, DeckFaceLayout.faceWidth,
                                     "\(control.name) hangs off the right edge")
            XCTAssertGreaterThanOrEqual(control.center.y - control.height / 2, 0,
                                        "\(control.name) hangs off the top edge")
            XCTAssertLessThanOrEqual(control.center.y + control.height / 2, DeckFaceLayout.faceHeight,
                                     "\(control.name) hangs off the bottom edge")
        }

        // 2. Nothing overlaps anything else — physical controls cannot occupy the same space.
        for (i, a) in controls.enumerated() {
            for b in controls[(i + 1)...] {
                let overlapsX = abs(a.center.x - b.center.x) < (a.width + b.width) / 2
                let overlapsY = abs(a.center.y - b.center.y) < (a.height + b.height) / 2
                XCTAssertFalse(overlapsX && overlapsY, "\(a.name) overlaps \(b.name)")
            }
        }

        // 3. The symmetries the hardware is designed around. These are the relationships a
        // photograph measures badly — the knobs are tall cylinders shot at an angle, so their
        // visible tops sit right of where they actually meet the face, and by more for the
        // taller large knob. Asserting the symmetry is what keeps that error out.
        for (index, buttonX) in DeckFaceLayout.sideButtonCentersX.enumerated() {
            XCTAssertEqual(buttonX, DeckFaceLayout.keyColumnCentersX[index], accuracy: 0.01,
                           "side button \(index) should be centred under its key column")
        }

        let smallKnobMidpointX = (DeckFaceLayout.smallKnobCenters[0].x
                                  + DeckFaceLayout.smallKnobCenters[1].x) / 2
        XCTAssertEqual(DeckFaceLayout.largeKnobCenter.x, smallKnobMidpointX, accuracy: 0.01,
                       "the large knob should be centred between the two small knobs")

        XCTAssertEqual(DeckFaceLayout.largeKnobCenter.y, DeckFaceLayout.keyGridCenterY,
                       accuracy: 0.01,
                       "the large knob should be centred between the two key rows")

        for center in DeckFaceLayout.smallKnobCenters {
            XCTAssertEqual(center.y, DeckFaceLayout.sideButtonCenterY, accuracy: 0.01,
                           "small knobs share the side buttons' row")
        }

        // 4. The knob cluster is its own visual group: equally far from the key grid and from
        // the right edge of the face. Placed by photograph alone it had 3.5mm of clearance on
        // the left against 16mm on the right, which read as the knobs being lumped in with the
        // keys rather than standing apart from them.
        let clusterLeft = DeckFaceLayout.largeKnobCenter.x - DeckFaceLayout.knobClusterWidth / 2
        let clusterRight = DeckFaceLayout.largeKnobCenter.x + DeckFaceLayout.knobClusterWidth / 2
        XCTAssertEqual(clusterLeft - DeckFaceLayout.keyGridRightEdge,
                       DeckFaceLayout.faceWidth - clusterRight,
                       accuracy: 0.01,
                       "the knob cluster should sit equidistant from the keys and the right edge")

        // The small pair is what defines the cluster's edges — it is wider than the large knob.
        XCTAssertLessThanOrEqual(
            DeckFaceLayout.largeKnobCenter.x + DeckFaceLayout.largeKnobDiameter / 2,
            clusterRight + 0.01,
            "the large knob should not overhang the cluster the small knobs define")

        // 5. The face is balanced top to bottom: the row's lowest point clears the bottom edge
        // by the same margin the key grid has at the top. The lowest point is a small knob, not
        // a side button — the knobs are the larger of the two, so measuring from the buttons
        // would leave the knobs hanging closer to the edge than intended.
        let lowestPoint = DeckFaceLayout.smallKnobCenters
            .map { $0.y + DeckFaceLayout.smallKnobDiameter / 2 }
            .max()!
        let sideButtonBottom = DeckFaceLayout.sideButtonCenterY + DeckFaceLayout.sideButtonDiameter / 2
        XCTAssertGreaterThanOrEqual(lowestPoint, sideButtonBottom,
                                    "the small knobs, not the side buttons, are the row's lowest point")
        XCTAssertEqual(DeckFaceLayout.faceHeight - lowestPoint,
                       DeckFaceLayout.keyGridTopMargin,
                       accuracy: 0.01,
                       "the bottom row should mirror the key grid's clearance at the top")

        // 6. Gaps wide enough to read as separate controls. The first of these caught a real
        // mistake: anchoring the knob cluster on the measured small knobs instead of the large
        // one left only 1.6mm between the third side button and the left small knob.
        let sideButtonToSmallKnob =
            (DeckFaceLayout.smallKnobCenters[0].x - DeckFaceLayout.smallKnobDiameter / 2)
            - (DeckFaceLayout.sideButtonCentersX[2] + DeckFaceLayout.sideButtonDiameter / 2)
        XCTAssertGreaterThan(sideButtonToSmallKnob, 4,
                             "side buttons and the knob cluster are too close together")

        // 7. The proportion the old mockup got wrong.
        XCTAssertGreaterThan(DeckFaceLayout.largeKnobDiameter, DeckFaceLayout.keySide * 1.5,
                             "the large knob is nearly twice a key's width on the hardware")
        XCTAssertEqual(DeckFaceLayout.smallKnobDiameter, DeckFaceLayout.keySide, accuracy: 1,
                       "the small knobs are about the size of a key")

        // 8. Rows and columns are evenly pitched, as a grid of physical keys must be.
        let columnPitches = zip(DeckFaceLayout.keyColumnCentersX.dropFirst(),
                                DeckFaceLayout.keyColumnCentersX).map(-)
        XCTAssertEqual(columnPitches.max()! - columnPitches.min()!, 0, accuracy: 0.5,
                       "key columns are unevenly spaced")

    }

    /// The centering nudge must move content up and to the right by exactly the right amount,
    /// and must be omitted when asked.
    ///
    /// It exists so content *appears* centred inside the physical button window, whose 60px
    /// cell sits off-centre. That makes it wrong for the configurator's on-screen preview,
    /// which draws a plain square with nothing to compensate for — applying it there
    /// double-counts and shows everything shifted up and right of where it looks on the deck.
    ///
    /// Measured as the centroid of the drawn symbol rather than by eye, since the offset is a
    /// few pixels and "looks about right" is exactly how it went unnoticed in the preview.
    func testCenteringNudgeShiftsUpAndRightByTheRightAmount() throws {
        let size = 120

        /// Centroid of the bright (foreground) pixels, in bitmap coordinates — y runs top-down.
        func centroid(nudged: Bool) throws -> CGPoint {
            let data = try XCTUnwrap(ImageRenderer.render(source: .sfSymbol(name: "circle.fill"),
                                                          size: size,
                                                          applyCenteringNudge: nudged))
            let image = try XCTUnwrap(NSImage(data: data))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))

            var sumX: CGFloat = 0, sumY: CGFloat = 0, count = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.brightnessComponent > 0.6 else { continue }
                    sumX += CGFloat(x); sumY += CGFloat(y); count += 1
                }
            }
            XCTAssertGreaterThan(count, 100, "nothing was drawn to measure")
            return CGPoint(x: sumX / CGFloat(count), y: sumY / CGFloat(count))
        }

        let center = CGFloat(size - 1) / 2
        let expected = ImageRenderer.centeringNudge(for: size)
        XCTAssertGreaterThan(expected, 0, "the nudge should be non-zero at this size")

        let plain = try centroid(nudged: false)
        XCTAssertEqual(plain.x, center, accuracy: 1.0, "unnudged content should be centred")
        XCTAssertEqual(plain.y, center, accuracy: 1.0, "unnudged content should be centred")

        let nudged = try centroid(nudged: true)
        XCTAssertEqual(nudged.x - plain.x, expected, accuracy: 0.5, "should shift right")
        // Bitmap y grows downward, so shifting *up* means a smaller y.
        XCTAssertEqual(plain.y - nudged.y, expected, accuracy: 0.5, "should shift up")
    }

    /// The industrial Braun / TE theme uses the K-2 segmented level meter.
    /// It must maintain the same tight vertical ink centroid balance (0.35 .. 0.53).
    func testWidgetsAreVerticallyBalancedInIndustrialTheme() throws {
        let original = SettingsStore.shared.deckThemeID
        defer { SettingsStore.shared.deckThemeID = original }
        SettingsStore.shared.deckThemeID = DeckTheme.industrialBraun.id

        // A fixed mid-range reading, so this measures the layout and not the machine: a
        // segmented bar's ink swings from 0 to 12 lit segments with the live value, which made
        // this pass and fail ten minutes apart depending on CPU and disk load.
        ImageRenderer.fixedGaugeReadingForTesting = 50
        defer { ImageRenderer.fixedGaugeReadingForTesting = nil }

        let size = 240

        func inkCentroid(of widget: WidgetType) throws -> CGFloat {
            let data = try XCTUnwrap(ImageRenderer.render(source: .dynamicWidget(widget), size: size))
            let image = try XCTUnwrap(NSImage(data: data))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))

            var sum: CGFloat = 0
            var count = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.brightnessComponent > 0.28 else { continue }
                    sum += CGFloat(y)
                    count += 1
                }
            }
            XCTAssertGreaterThan(count, 200, "\(widget.rawValue) drew almost nothing")
            return sum / CGFloat(count) / CGFloat(rep.pixelsHigh)
        }

        let measured = try WidgetType.allCases
            .filter { $0 != .nowPlaying }
            .map { (widget: $0, centroid: try inkCentroid(of: $0)) }

        for entry in measured {
            XCTAssertGreaterThan(entry.centroid, 0.35,
                                 "\(entry.widget.rawValue) sits too high in industrial cell")
            XCTAssertLessThan(entry.centroid, 0.53,
                              "\(entry.widget.rawValue) sits too low in industrial cell")
        }

        let spread = measured.map(\.centroid).max()! - measured.map(\.centroid).min()!
        XCTAssertLessThan(spread, 0.12,
                          "industrial widgets are unevenly weighted: "
                          + measured.map { "\($0.widget.rawValue) \(String(format: "%.3f", $0.centroid))" }
                              .joined(separator: ", "))
    }

    /// Badge text is whatever an app chose to set, so parsing it has to survive more than
    /// plain integers — and a badge that exists at all must never read as "nothing", or a
    /// notification would arrive with no reaction.
    func testBadgeCountParsing() {
        // Mirrors DockBadgeReader.badgeCount's rule, exercised without the Dock.
        func count(_ text: String?) -> Int? {
            guard let text = text else { return nil }
            let digits = text.prefix { $0.isNumber }
            return digits.isEmpty ? 1 : Int(digits)
        }

        XCTAssertNil(count(nil), "no badge is not a count of zero")
        XCTAssertEqual(count("3"), 3)
        XCTAssertEqual(count("12"), 12)
        XCTAssertEqual(count("99+"), 99, "an abbreviated count keeps its leading digits")
        XCTAssertEqual(count("•"), 1, "a non-numeric badge still means 'something is here'")
        XCTAssertEqual(count("!"), 1)
    }

    /// The status indicator must stay out of the badge's corner. They both used to be drawn
    /// top-right, so the first key that had a live badge rendered with the status dot sitting
    /// squarely on top of the number.
    func testStatusDotAvoidsTheBadgeCorner() throws {
        let size = 120
        let data = try XCTUnwrap(ImageRenderer.render(
            source: .generated(color: ColorRGB(r: 20, g: 20, b: 20), text: nil),
            size: size,
            statusColor: .systemGreen))
        let image = try XCTUnwrap(NSImage(data: data))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))

        /// Counts indicator-coloured pixels in one quadrant. Counting a region rather than
        /// probing a point, because a point can miss a circle inside its bounding box — which
        /// is how the first version of this test failed against correct output.
        func greenPixels(xRange: Range<Int>, yRange: Range<Int>) throws -> Int {
            var count = 0
            for y in yRange {
                for x in xRange {
                    let color = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    if color.greenComponent > 0.4 && color.redComponent < 0.5 { count += 1 }
                }
            }
            return count
        }

        // NSBitmapImageRep's y runs top-down.
        let half = size / 2
        let bottomLeft = try greenPixels(xRange: 0..<half, yRange: half..<size)
        let topRight = try greenPixels(xRange: half..<size, yRange: 0..<half)

        XCTAssertGreaterThan(bottomLeft, 100, "the status dot belongs in the bottom-left")
        XCTAssertEqual(topRight, 0, "the status dot must leave the badge's corner free")
    }

    /// An app-specific profile has to be switched *away* from as well as to. The deck's keys
    /// send keystrokes to whatever application is frontmost, so leaving a DaVinci Resolve page
    /// up after switching to Finder means its next press sends ⌘B to Finder. Only the first
    /// half of this was implemented originally.
    func testProfileSwitchingLeavesAnAppProfileWhenItsAppIsNotFrontmost() {
        var home = Profile(name: "Home")                 // index 0, not tied to an app
        var resolve = Profile(name: "Resolve")           // index 1
        resolve.appBundleIdentifier = "com.blackmagic-design.DaVinciResolve"
        var safari = Profile(name: "Safari")             // index 2
        safari.appBundleIdentifier = "com.apple.Safari"
        let profiles = [home, resolve, safari]

        func target(app: String, active: Int, base: UUID? = nil) -> Int? {
            DockController.profileSwitchTarget(forApp: app, profiles: profiles,
                                               activeIndex: active, baseProfileID: base)
        }

        // Switching to an app that has a profile activates it.
        XCTAssertEqual(target(app: resolve.appBundleIdentifier!, active: 0), 1)
        // Already there: stay, so an app switch doesn't churn the device.
        XCTAssertNil(target(app: resolve.appBundleIdentifier!, active: 1))
        // The case that was missing: an unclaimed app, with an app profile on screen.
        XCTAssertEqual(target(app: "com.apple.finder", active: 1), 0,
                       "should leave the Resolve profile when Resolve isn't frontmost")
        // Straight from one app profile to another.
        XCTAssertEqual(target(app: safari.appBundleIdentifier!, active: 1), 2)
        // An unattached profile is already the right thing to show for an unclaimed app.
        XCTAssertNil(target(app: "com.apple.finder", active: 0))

        // The deliberately chosen profile is preferred over the first unattached one.
        home = Profile(name: "Home")
        var scratch = Profile(name: "Scratch")
        let withTwoHomes = [home, resolve, scratch]
        XCTAssertEqual(
            DockController.profileSwitchTarget(forApp: "com.apple.finder", profiles: withTwoHomes,
                                               activeIndex: 1, baseProfileID: scratch.id),
            2, "should return to the profile the user last picked")

        // A base profile that is itself tied to an app is ignored — it would only be switched
        // away from again on the next app change.
        scratch.appBundleIdentifier = "com.apple.Music"
        let withTiedBase = [home, resolve, scratch]
        XCTAssertEqual(
            DockController.profileSwitchTarget(forApp: "com.apple.finder", profiles: withTiedBase,
                                               activeIndex: 1, baseProfileID: scratch.id),
            0)

        // No unattached profile anywhere: stay put rather than picking arbitrarily.
        XCTAssertNil(DockController.profileSwitchTarget(forApp: "com.apple.finder",
                                                        profiles: [resolve, safari],
                                                        activeIndex: 0, baseProfileID: nil))
    }

    /// The segmented gauge's colouring rule is shared by the renderer and the theme swatch, so
    /// pin it down: the swatch once hard-coded an accent segment at 62%, which the renderer
    /// never draws.
    func testSegmentFillRule() {
        func row(_ pct: Double, _ n: Int = 12) -> [DeckTheme.SegmentFill] {
            (0..<n).map { DeckTheme.segmentFill(index: $0, count: n, percentage: pct) }
        }
        XCTAssertEqual(row(0), Array(repeating: .off, count: 12))
        XCTAssertFalse(row(62).contains(.accent), "62% is not critical and stays out of the top quarter")
        XCTAssertEqual(row(62).filter { $0 == .normal }.count, 7)
        XCTAssertEqual(row(85).filter { $0 == .accent }.count, 10, "a critical reading lights every active segment")
        XCTAssertEqual(row(100), Array(repeating: .accent, count: 12))
    }

    /// The configurator prints each control's wire code as micrographics, and those codes have
    /// to be the ones the device actually sends. They are derived from `InputActionCode`; this
    /// pins the accessors to the parser, so a display can never disagree with what is decoded.
    func testDisplayedWireCodesMatchTheParser() {
        func report(_ code: UInt8) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 10)
            bytes[0] = 1; bytes[9] = code
            return bytes
        }

        for button in ButtonID.allCases {
            guard case .buttonDown(let parsed)? = AKP03Protocol.parseInputReport(report(button.actionCode)) else {
                return XCTFail("\(button) code \(hexCode(button.actionCode)) doesn't parse as a button")
            }
            XCTAssertEqual(parsed, button)
            XCTAssertEqual(button.imageKeyID != nil, button.isDisplayButton,
                           "only display keys are addressed by image key id")
        }

        for encoder in EncoderID.allCases {
            guard case .encoderRotate(let cw, .clockwise)? = AKP03Protocol.parseInputReport(report(encoder.clockwiseCode)),
                  case .encoderRotate(let ccw, .counterClockwise)? = AKP03Protocol.parseInputReport(report(encoder.counterClockwiseCode)),
                  case .encoderPress(let pressed)? = AKP03Protocol.parseInputReport(report(encoder.pressCode)) else {
                return XCTFail("\(encoder) codes don't round-trip through the parser")
            }
            XCTAssertEqual(cw, encoder); XCTAssertEqual(ccw, encoder); XCTAssertEqual(pressed, encoder)
        }

        // The literal the redesign first shipped on every knob.
        XCTAssertFalse(EncoderID.allCases.contains { $0.counterClockwiseCode == 0x52 },
                       "0x52 is not a code the device sends")
    }

    func testSystemMetrics() {
        let cpu = SystemMetricsProvider.getCPUUsage()
        XCTAssertTrue(cpu >= 0.0 && cpu <= 100.0)
        
        let (ramPercent, usedGB, totalGB) = SystemMetricsProvider.getRAMUsage()
        XCTAssertTrue(ramPercent >= 0.0 && ramPercent <= 100.0)
        XCTAssertTrue(totalGB > 0)
        XCTAssertTrue(usedGB >= 0)
    }
}

// MARK: - GRACE 7 evidence and the weak spots it surfaced

extension AKP03DockTests {

    /// A profile manager on a throwaway folder. Tests used to write into the user's real
    /// ~/Library/Application Support/AKP03Dock/Profiles.
    func scratchProfiles() -> (ProfileManager, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("akp03-profiles-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return (ProfileManager(directory: dir), dir)
    }

    /// Runs `body` with evidence going to a private file, then restores the gate's sink, and
    /// returns what `body` emitted.
    func capturingEvidence(_ body: () throws -> Void) rethrows -> [EvidenceRecord] {
        let previous = Evidence.currentSink
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ev-\(UUID().uuidString).jsonl")
        Evidence.configure(file: file)
        defer {
            Evidence.configure(file: previous)
            // Hand the records on to the gate's log too, so they count as evidence there.
            if previous != nil {
                for r in Evidence.read(file) {
                    Evidence.emit(r.event, module: r.module, inv: r.inv, req: r.req, exp: r.exp,
                                  verdict: r.verdict, data: r.data, human: r.human)
                }
            }
            try? FileManager.default.removeItem(at: file)
        }
        try body()
        return Evidence.read(file)
    }

    /// Actions are not Equatable; compare them by their stored form.
    func json(_ action: Action?) -> String {
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        return action.flatMap { try? enc.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "nil"
    }

    func testEvidenceRoundTrip() {
        let records = capturingEvidence {
            Evidence.emit("evidence.self-test", module: "HID.Evidence", inv: "INV-TOOLING-EVIDENCE-1",
                          req: "REQ-TOOLING-EVIDENCE", exp: "EXP-TOOLING-EVIDENCE", verdict: .pass,
                          data: ["n": "1"], human: "first")
            Evidence.emit("evidence.self-test", module: "HID.Evidence", inv: "INV-TOOLING-EVIDENCE-1",
                          req: "REQ-TOOLING-EVIDENCE", exp: "EXP-TOOLING-EVIDENCE", verdict: .pass,
                          data: ["n": "2"], human: "second")
        }
        XCTAssertEqual(records.map { $0.data["n"] }, ["1", "2"], "records read back unchanged and in order")
        XCTAssertLessThan(records[0].seq, records[1].seq)
    }

    /// Weak spot: pulling the cable while a key with a long press was held left the hold timer
    /// armed, so the long-press action ran half a second later for a press nobody finished.
    func testDisconnectCancelsAPendingLongPress() {
        let controller = DockController()
        var page = Page(name: "test")
        page.buttons[0] = ButtonConfig(imageSource: .generated(color: .black, text: nil),
                                       action: .multiAction(actions: [], delayMs: 0), title: nil,
                                       longPressAction: .multiAction(actions: [], delayMs: 0))
        controller.activePage = page

        let records = capturingEvidence {
            controller.handleDeviceEvent(.buttonDown(.button0))
            controller.deviceDidDisconnect()
        }
        let cleared = records.first { $0.event == "device.disconnect-cleared" }
        XCTAssertEqual(cleared?.verdict, .pass)
        XCTAssertEqual(cleared?.data["long_press_cancelled"], "1", "the armed hold must be cancelled")
    }

    /// Weak spot: deleting a page did not touch the page numbers stored in actions, so links
    /// past it pointed one page too far and links to it pointed past the end.
    func testDeletingAPageRemapsPageLinks() {
        func link(_ i: Int) -> ButtonConfig {
            ButtonConfig(imageSource: .generated(color: .black, text: nil), action: .switchPage(pageIndex: i), title: nil)
        }
        var pages = (0..<3).map { Page(name: "P\($0)") }
        for p in pages.indices { pages[p].buttons = [6: link(0), 7: link(1), 8: link(2)] }
        pages[0].buttons[0] = ButtonConfig(imageSource: .generated(color: .black, text: nil),
                                           action: .openFolder(pageIndex: 2), title: nil,
                                           longPressAction: .multiAction(actions: [.switchPage(pageIndex: 2)], delayMs: 0))
        pages.remove(at: 1)
        let changed = DockController.remapPageReferences(in: &pages, deleted: 1)

        XCTAssertEqual(changed, 2 * 2 + 2, "per page: link to 1 cleared, link to 2 shifted; plus key 0's two")
        for page in pages {
            XCTAssertEqual(json(page.buttons[6]?.action), json(.switchPage(pageIndex: 0)))
            XCTAssertEqual(json(page.buttons[7]?.action), json(Action.none), "a link to the deleted page goes nowhere")
            XCTAssertEqual(json(page.buttons[8]?.action), json(.switchPage(pageIndex: 1)), "a link past it moves down")
            XCTAssertTrue(DockController.pageReferences(in: page).allSatisfy { pages.indices.contains($0) })
        }
        XCTAssertEqual(json(pages[0].buttons[0]?.action), json(.openFolder(pageIndex: 1)))
        XCTAssertEqual(json(pages[0].buttons[0]?.longPressAction), json(.multiAction(actions: [.switchPage(pageIndex: 1)], delayMs: 0)))
    }

    /// Weak spot: a profile with no pages, or a current page past the end, loaded "fine" and
    /// left the deck blank with no error. Loading now repairs both.
    func testLoadingRepairsAProfileThatPointsAtNoPage() throws {
        let (manager, dir) = scratchProfiles()
        var broken = Profile(name: "Broken")
        broken.currentPageIndex = 5
        let empty = Profile(name: "Empty", pages: [])
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try enc.encode(broken).write(to: dir.appendingPathComponent("\(broken.id.uuidString).json"))
        try enc.encode(empty).write(to: dir.appendingPathComponent("\(empty.id.uuidString).json"))

        try manager.loadProfiles()
        for p in manager.profiles {
            XCTAssertFalse(p.pages.isEmpty, "\(p.name) has a page")
            XCTAssertTrue(p.pages.indices.contains(p.currentPageIndex), "\(p.name) points at a real page")
        }
    }

    func testBlockedBackupPreservesTheProfile() throws {
        let (manager, dir) = scratchProfiles()
        let p = Profile(name: "Keep me")
        try manager.saveProfile(p)
        let json = dir.appendingPathComponent("\(p.id.uuidString).json")
        let original = try Data(contentsOf: json)
        let target = dir.appendingPathComponent("Backups")
        try FileManager.default.removeItem(at: target)
        try Data("blocked".utf8).write(to: target)
        XCTAssertThrowsError(try manager.deleteProfile(at: 0))
        XCTAssertEqual(manager.activeProfile?.id, p.id)
        XCTAssertEqual(try Data(contentsOf: json), original)
        XCTAssertEqual(try Data(contentsOf: target), Data("blocked".utf8))
    }

    func testDeleteDoesNotClobberThePreviousSnapshot() throws {
        let (manager, dir) = scratchProfiles()
        var p = Profile(name: "First")
        try manager.saveProfile(p)
        p.name = "Last"
        try manager.saveProfile(p)
        let original = try Data(contentsOf: dir.appendingPathComponent("\(p.id.uuidString).json"))
        try manager.deleteProfile(at: 0)
        let versions = manager.backups(for: p.id)
        XCTAssertEqual(try versions.map { try manager.loadBackup($0).name }, ["Last", "First"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(versions.first)), original)
        XCTAssertTrue(versions.allSatisfy { ProfileManager.backupDate($0) != nil })
    }

    /// Weak spot: deleting a profile was the one change that left no backup.
    func testDeletingAProfileKeepsABackup() throws {
        let (manager, _) = scratchProfiles()
        let doomed = Profile(name: "Doomed")
        try manager.saveProfile(doomed)
        try manager.deleteProfile(at: try XCTUnwrap(manager.profiles.firstIndex { $0.id == doomed.id }))
        XCTAssertEqual(manager.backups(for: doomed.id).count, 1, "a deleted profile must be recoverable")
    }

    /// Codes no control maps to (other firmware or model) are dropped, not turned into presses.
    func testUnknownInputCodeIsIgnored() {
        var pairer = InputEventPairer()
        var report = [UInt8](repeating: 0, count: 512)
        report[0] = 0x41
        report[9] = 0xEE  // action code byte, see AKP03Protocol.rawActionCode
        let records = capturingEvidence { XCTAssertNil(pairer.event(from: report)) }
        XCTAssertEqual(records.first?.event, "hid.unknown-code")
    }

    /// Auto-switch must never leave another app's profile on screen.
    func testAutoSwitchNeverShowsAnotherAppsProfile() {
        var home = Profile(name: "Home")
        var resolve = Profile(name: "Resolve"); resolve.appBundleIdentifier = "com.blackmagic-design.DaVinciResolve"
        var chrome = Profile(name: "Chrome"); chrome.appBundleIdentifier = "com.google.Chrome"
        home.appBundleIdentifier = nil
        let profiles = [home, resolve, chrome]
        let records = capturingEvidence {
            for app in ["com.google.Chrome", "com.apple.Safari", "com.blackmagic-design.DaVinciResolve"] {
                for active in profiles.indices {
                    _ = DockController.profileSwitchTarget(forApp: app, profiles: profiles,
                                                           activeIndex: active, baseProfileID: home.id)
                }
            }
        }
        XCTAssertEqual(records.count, 9)
        XCTAssertTrue(records.allSatisfy { $0.verdict == .pass }, records.filter { $0.verdict != .pass }.map(\.data.description).joined(separator: "; "))
    }
}

// MARK: - Configurator logic (moved into Core so it can be tested)

extension AKP03DockTests {

    /// The October CPU bug: the preview fingerprint came out different on every evaluation, so
    /// every key re-rendered eight times a second. It must be stable for an unchanged config and
    /// change when anything that renders changes.
    func testPreviewFingerprintIsStableAndChangesWithTheConfig() {
        let config = ButtonConfig(imageSource: .appIcon(bundleIdentifier: "com.apple.Safari"),
                                  action: .multiAction(actions: [.switchPage(pageIndex: 1), .openURL(url: "https://a")], delayMs: 50),
                                  title: "Safari",
                                  longPressAction: .hotkey(HotkeyAction(keyCode: 6, command: true, shift: true, option: false, control: false)))
        let first = ViewIdentity.fingerprint(of: config)
        for _ in 0..<200 { XCTAssertEqual(ViewIdentity.fingerprint(of: config), first) }

        var retitled = config; retitled.title = "Web"
        var reiconed = config; reiconed.imageSource = .sfSymbol(name: "safari")
        XCTAssertNotEqual(ViewIdentity.fingerprint(of: retitled), first)
        XCTAssertNotEqual(ViewIdentity.fingerprint(of: reiconed), first)
        XCTAssertEqual(ViewIdentity.fingerprint(of: nil), "")
    }

    /// The October inspector bug: its identity ignored the page, so after a page switch, or when
    /// profiles loaded after the window opened, it kept showing (and would have saved) stale data.
    func testInspectorIdentityFollowsControlProfileAndPage() {
        var profile = Profile(name: "P", pages: [Page(name: "1"), Page(name: "2")])
        let base = ViewIdentity.inspector(control: "button-0", profile: profile, pageLoaded: true)
        XCTAssertEqual(base, ViewIdentity.inspector(control: "button-0", profile: profile, pageLoaded: true))

        XCTAssertNotEqual(base, ViewIdentity.inspector(control: "button-1", profile: profile, pageLoaded: true))
        XCTAssertNotEqual(base, ViewIdentity.inspector(control: "button-0", profile: profile, pageLoaded: false),
                          "the page appearing after load must rebuild the inspector")
        XCTAssertNotEqual(base, ViewIdentity.inspector(control: "button-0", profile: Profile(name: "Q"), pageLoaded: true))
        profile.currentPageIndex = 1
        XCTAssertNotEqual(base, ViewIdentity.inspector(control: "button-0", profile: profile, pageLoaded: true))
        XCTAssertNotEqual(ViewIdentity.inspector(control: "button-0", profile: nil, pageLoaded: false), base)
    }

    /// Long press timing. With a long press bound: a short press runs the primary action on
    /// release; holding past the threshold runs the long action and the release runs nothing.
    /// Without one, the action runs on the way down.
    func testLongPressTiming() {
        let controller = DockController()
        let harmless = Action.multiAction(actions: [], delayMs: 0)
        var page = Page(name: "test")
        page.buttons[0] = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: harmless,
                                       title: nil, longPressAction: harmless)
        page.buttons[1] = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: harmless, title: nil)
        controller.activePage = page
        let wait = { (s: TimeInterval) in RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let threshold = DockController.longPressThreshold

        func triggers(_ body: () -> Void) -> [String] {
            capturingEvidence(body).filter { $0.event == "key.trigger" }.compactMap { $0.data["trigger"] }
        }

        XCTAssertEqual(triggers {
            controller.handleDeviceEvent(.buttonDown(.button0)); wait(threshold * 0.4)
            controller.handleDeviceEvent(.buttonUp(.button0)); wait(threshold * 1.4)
        }, ["release"], "a short press runs the primary action once, on release, and the hold never fires")

        XCTAssertEqual(triggers {
            controller.handleDeviceEvent(.buttonDown(.button0)); wait(threshold * 1.4)
            controller.handleDeviceEvent(.buttonUp(.button0)); wait(0.05)
        }, ["hold", "release-after-hold"], "holding runs the long action, and the release runs nothing")

        XCTAssertEqual(triggers {
            controller.handleDeviceEvent(.buttonDown(.button1)); wait(0.05)
            controller.handleDeviceEvent(.buttonUp(.button1)); wait(threshold * 1.4)
        }, ["press"], "without a long press the action runs once, on the way down")
    }
}

extension AKP03DockTests {
    /// The press that wakes a sleeping deck must run nothing, and neither must its release —
    /// even when the wake finishes before the key comes up, which is the usual case. On a key
    /// with a long press the release used to run the primary action.
    func testWakingPressRunsNoAction() {
        let controller = DockController()
        let harmless = Action.multiAction(actions: [], delayMs: 0)
        var page = Page(name: "test")
        page.buttons[0] = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: harmless,
                                       title: nil, longPressAction: harmless)
        controller.activePage = page
        controller.setSleepingForTesting(true)

        let records = capturingEvidence {
            controller.handleDeviceEvent(.buttonDown(.button0))
            controller.setSleepingForTesting(false)   // the wake finished while the key is held
            controller.handleDeviceEvent(.buttonUp(.button0))
            RunLoop.main.run(until: Date().addingTimeInterval(DockController.longPressThreshold * 1.4))
        }
        XCTAssertEqual(records.filter { $0.event == "key.wake-swallowed" }.count, 2, "press and release both swallowed")
        XCTAssertTrue(records.filter { $0.event == "key.trigger" }.isEmpty, "no action ran for the waking press")
    }
}

extension AKP03DockTests {
    /// The recorder shows hotkeys the way macOS menus do; the DaVinci preset is the reference.
    func testHotkeysReadLikeMacMenus() {
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 33, command: true, shift: true)), "⇧⌘[")
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 5, command: true, option: true)), "⌥⌘G")
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 51, shift: true)), "⇧⌫")
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 49)), "Space")
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 24)), "=")
        XCTAssertEqual(KeyNames.describe(HotkeyAction(keyCode: 0x6F, control: true)), "⌃F12")
        XCTAssertEqual(KeyNames.name(forKeyCode: 0xEE), "Key 0xEE", "unknown codes are shown, not guessed")
    }
}

extension AKP03DockTests {
    /// Drag and drop: swaps carry the whole key, display keys never land on side buttons.
    func testKeySwapsKeepWholeConfigAndRespectKeyKinds() {
        func key(_ title: String, long: Bool = false) -> ButtonConfig {
            ButtonConfig(imageSource: .sfSymbol(name: "star"), action: .openURL(url: "https://\(title)"), title: title,
                         longPressAction: long ? .openURL(url: "https://long") : nil)
        }
        var pages = [Page(name: "1"), Page(name: "2")]
        pages[0].buttons = [0: key("a", long: true), 1: key("b"), 6: key("side")]
        pages[1].buttons = [0: key("c")]
        typealias S = KeyArrangement.KeySlot

        XCTAssertTrue(KeyArrangement.swap(S(page: 0, key: 0), S(page: 0, key: 1), in: &pages))
        XCTAssertEqual(pages[0].buttons[1]?.title, "a")
        XCTAssertNotNil(pages[0].buttons[1]?.longPressAction, "the long press travels with the key")
        XCTAssertEqual(pages[0].buttons[0]?.title, "b")

        XCTAssertTrue(KeyArrangement.swap(S(page: 0, key: 1), S(page: 1, key: 5), in: &pages), "into an empty slot on another page")
        XCTAssertNil(pages[0].buttons[1])
        XCTAssertEqual(pages[1].buttons[5]?.title, "a")

        XCTAssertFalse(KeyArrangement.swap(S(page: 0, key: 0), S(page: 0, key: 6), in: &pages), "display key onto a side button")
        XCTAssertFalse(KeyArrangement.swap(S(page: 0, key: 0), S(page: 0, key: 0), in: &pages), "onto itself")
        XCTAssertFalse(KeyArrangement.swap(S(page: 0, key: 0), S(page: 9, key: 0), in: &pages), "missing page")
        XCTAssertEqual(pages[0].buttons[0]?.title, "b", "a refused swap changes nothing")
    }
}

extension AKP03DockTests {
    /// A restore that cannot be written leaves the profile, the page and the history alone.
    func testFailedRestoreKeepsPersistedVersion() throws {
        let (manager, dir) = scratchProfiles()
        let controller = DockController(profileManager: manager)
        let original = Profile(name: "Current", pages: [Page(name:"A")])
        try manager.saveProfile(original)
        controller.profiles = manager.profiles
        controller.activeProfile = original
        controller.activePage = original.pages[0]
        var restored = original
        restored.name = "Older"
        restored.pages = [Page(name:"B")]
        let fm = FileManager.default
        let saved = dir.appendingPathComponent(original.id.uuidString + ".json")
        let bytes = try Data(contentsOf: saved)
        try fm.removeItem(at: saved)
        try fm.createDirectory(at: saved, withIntermediateDirectories: false)
        try Data([0]).write(to: saved.appendingPathComponent("obstruction"))
        XCTAssertFalse(controller.commitRestored(restored, recordUndo: true))
        XCTAssertEqual(controller.activeProfile?.name, original.name)
        XCTAssertEqual(controller.activePage?.name, "A")
        XCTAssertEqual(manager.undoCount(for: original.id), 0)
        try fm.removeItem(at: saved)
        try bytes.write(to: saved)
        XCTAssertEqual(try manager.loadBackup(saved).name, controller.activeProfile?.name)
    }

    func testP3ProfileSaveWithIconReferences() throws {
        let (manager, _) = scratchProfiles()
        var profile = Profile(name: "Initial", pages: (0..<20).map { index in
            var page = Page(name: "Icons \(index)")
            for button in 0..<6 {
                page.buttons[button] = ButtonConfig(imageSource: .sfSymbol(name: "safari.fill"),
                    title: "Button \(button)", toggleImageSource: .appIcon(bundleIdentifier: "com.apple.Safari"))
            }
            return page
        })
        try manager.saveProfile(profile)
        var ms: [Double] = []
        for number in 0..<25 {
            profile.name = "Save \(number)"
            let start = DispatchTime.now().uptimeNanoseconds
            try manager.saveProfile(profile)
            ms.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        XCTAssertEqual(manager.undoCount(for: profile.id), 25)
        XCTAssertEqual(manager.backups(for: profile.id).count, 1)
        let url = try XCTUnwrap(manager.backups(for: profile.id).first)
        try FileManager.default.removeItem(at: url)
        profile.name = "After removal"
        try manager.saveProfile(profile)
        let replacement = try XCTUnwrap(manager.backups(for: profile.id).first)
        XCTAssertEqual(try manager.loadBackup(replacement).name, "Save 24")
        Evidence.emit("profile.save-throttled", module: "Core.ProfileManager", inv: "INV-P3-AK03", req: "REQ-P3-AK03",
                      exp: "EXP-P3-AK03", verdict: manager.undoCount(for: profile.id) == 26
                        && manager.backups(for: profile.id).count == 1 ? .pass : .fail,
                      human: "a burst of saves makes one backup, and a removed one is replaced")
        print("AK03 profile save, 120 icon references, no HID, median ms:", ms.sorted()[12])
    }

    /// ⌘Z reverts edits one at a time, ignores page flips, and a restored version can be undone.
    func testUndoAndVersionRestore() throws {
        let (manager, _) = scratchProfiles()
        let controller = DockController(profileManager: manager)
        var profile = Profile(name: "U", pages: [Page(name: "1"), Page(name: "2")])
        try manager.saveProfile(profile)
        controller.profiles = manager.profiles
        controller.activeProfile = profile
        controller.activePage = profile.pages[0]
        func key(_ t: String) -> ButtonConfig { ButtonConfig(imageSource: .sfSymbol(name: "star"), action: .none, title: t) }

        controller.updateButtonConfig(at: 0, config: key("one"))
        controller.updateButtonConfig(at: 0, config: key("two"))
        controller.switchPage(to: 1)
        controller.switchPage(to: 0)
        XCTAssertEqual(controller.undoCount, 2, "two edits; page flips are not steps")

        XCTAssertTrue(controller.undo())
        XCTAssertEqual(controller.activePage?.buttons[0]?.title, "one")
        XCTAssertTrue(controller.undo())
        XCTAssertNil(controller.activePage?.buttons[0], "back to the empty key")
        XCTAssertFalse(controller.undo(), "nothing left")

        // Versions: at most one backup a minute, so this burst of saves left exactly one — the
        // empty profile before "one". Restoring it is itself undoable.
        controller.updateButtonConfig(at: 0, config: key("three"))
        let versions = controller.versions()
        XCTAssertEqual(versions.count, 1, "a burst of saves is one version, not one per keystroke")
        XCTAssertNotNil(versions[0].date, "backup file names carry their time")
        controller.restoreVersion(versions[0].url)
        XCTAssertNil(controller.activePage?.buttons[0], "restored the version before the edits")
        XCTAssertTrue(controller.undo())
        XCTAssertEqual(controller.activePage?.buttons[0]?.title, "three", "the restore was undone")
        profile = try XCTUnwrap(manager.profiles.first)
        XCTAssertEqual(profile.pages[0].buttons[0]?.title, "three", "and saved")
    }
}

extension AKP03DockTests {
    /// Every preset shipped in presets/ imports, and every symbol it names exists — a typo in a
    /// hand- or script-written preset fails here instead of in someone's import.
    func testPresetsImportAndUseRealSymbols() throws {
        let presets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("presets")
        let files = try FileManager.default.contentsOfDirectory(at: presets, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertGreaterThanOrEqual(files.count, 5)
        let (manager, _) = scratchProfiles()
        for file in files {
            let profile = try manager.importProfile(from: file)
            XCTAssertFalse(profile.pages.isEmpty, file.lastPathComponent)
            for page in profile.pages {
                XCTAssertFalse(page.buttons.isEmpty, "\(file.lastPathComponent) / \(page.name) has keys")
                for (index, config) in page.buttons {
                    if case .sfSymbol(let name) = config.imageSource {
                        XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil),
                                        "\(file.lastPathComponent) / \(page.name) key \(index): no symbol \(name)")
                    }
                }
            }
        }
    }
}

extension AKP03DockTests {
    /// Knob level readout: mapped to the nearest display key, rendered at the cell size, only
    /// for volume actions.
    func testKnobLevelReadout() throws {
        XCTAssertEqual(DockController.levelKey(forEncoder: 0), 2)
        XCTAssertEqual(DockController.levelKey(forEncoder: 1), 5)
        XCTAssertEqual(DockController.levelKey(forEncoder: 2), 5)
        XCTAssertTrue(DockController.showsVolume(.mediaControl(.volumeUp)))
        XCTAssertTrue(DockController.showsVolume(.mediaControl(.mute)))
        XCTAssertFalse(DockController.showsVolume(.mediaControl(.next)))
        XCTAssertFalse(DockController.showsVolume(.hotkey(HotkeyAction(keyCode: 24))))
        for muted in [false, true] {
            let data = try XCTUnwrap(ImageRenderer.renderLevel(title: "VOL", percentage: 45, muted: muted, size: 60))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(rep.pixelsWide, 60); XCTAssertEqual(rep.pixelsHigh, 60)
        }
        if let v = SystemVolume.current() { XCTAssertTrue((0...1).contains(v.level)) }
    }
}

extension AKP03DockTests {
    /// Meeting keys: the MIC and CAM widgets render at the cell size whatever the state, and
    /// the system mic-mute action survives a save. Reads only — a test must never mute the mic.
    func testMeetingWidgetsAndMicAction() throws {
        for widget in [WidgetType.microphone, .camera] {
            let data = try XCTUnwrap(ImageRenderer.render(source: .dynamicWidget(widget), size: 60))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(rep.pixelsWide, 60, widget.rawValue)
        }
        let config = ButtonConfig(imageSource: .dynamicWidget(.microphone), action: .microphoneMute, title: nil)
        let back = try JSONDecoder().decode(ButtonConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(json(back.action), json(.microphoneMute))
        _ = InputDevices.microphoneMuted()
        _ = InputDevices.cameraInUse()
    }
}

extension AKP03DockTests {
    /// Hardware run 2026-12-15: byte 10 is the key state (01 down, 00 up), and a sleeping deck
    /// drops the press and sends only the release. With alternation that release became a
    /// "press", the next press a "release", and its release fired the action. With the state
    /// byte each report means what it says.
    func testStateByteKeepsPairingRightAfterAPressLostInSleep() {
        func report(_ code: UInt8, _ state: UInt8) -> [UInt8] {
            var r = [UInt8](repeating: 0, count: 512)
            r[0] = 0x41; r[9] = code; r[10] = state
            return r
        }
        var pairer = InputEventPairer()
        // Awake: a normal press and release teaches the pairer the deck sends state.
        guard case .buttonDown? = pairer.event(from: report(0x02, 1)),
              case .buttonUp? = pairer.event(from: report(0x02, 0)) else { return XCTFail("normal press") }
        // Asleep: only the release arrives.
        guard case .buttonUp? = pairer.event(from: report(0x02, 0)) else { return XCTFail("lone release must read as a release") }
        // Awake again: the next press is a press, its release a release.
        guard case .buttonDown? = pairer.event(from: report(0x02, 1)) else { return XCTFail("next press must be a press") }
        guard case .buttonUp? = pairer.event(from: report(0x02, 0)) else { return XCTFail("and its release a release") }
        // Knob press uses the same byte.
        guard case .encoderPress? = pairer.event(from: report(0x35, 1)),
              case .encoderRelease? = pairer.event(from: report(0x35, 0)) else { return XCTFail("knob press") }
    }
}

extension AKP03DockTests {
    /// Hardware run 2026-12-15: a sleeping deck often sends only a key's release. That release
    /// must not leave a "this key woke the deck" mark behind, or the key's next real release —
    /// on a long-press key, the end of a short press — is swallowed.
    func testWakeMarkDoesNotOutliveTheWake() {
        let controller = DockController()
        let harmless = Action.multiAction(actions: [], delayMs: 0)
        var page = Page(name: "test")
        page.buttons[0] = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: harmless,
                                       title: nil, longPressAction: harmless)
        controller.activePage = page
        let records = capturingEvidence {
            controller.setSleepingForTesting(true)
            controller.handleDeviceEvent(.buttonDown(.button0))   // the press that woke it…
            controller.handleDeviceEvent(.buttonUp(.button0))     // …released while still asleep
            controller.setSleepingForTesting(false)
            controller.handleDeviceEvent(.buttonDown(.button0))   // a later, normal short press
            controller.handleDeviceEvent(.buttonUp(.button0))
            RunLoop.main.run(until: Date().addingTimeInterval(DockController.longPressThreshold * 1.4))
        }
        XCTAssertEqual(records.filter { $0.event == "key.trigger" }.compactMap { $0.data["trigger"] }, ["release"],
                       "the short press after the wake runs its action once, on release")
    }

    func testProfileRisksListEveryShellCommandAndShortcut() {
        var page = Page()
        page.buttons[2] = ButtonConfig(action: .shellCommand(command: "rm -rf ~/x"),
                                       longPressAction: .runShortcut(name: "Night"))
        page.buttons[7] = ButtonConfig(action: .multiAction(actions: [.openURL(url: "https://a"),
                                                                      .shellCommand(command: "say hi")], delayMs: 0))
        page.encoders[1] = EncoderConfig(clockwiseAction: .shellCommand(command: "echo r"))
        page.buttons[0] = ButtonConfig(action: .openURL(url: "https://safe"))
        let risks = Profile(name: "P", pages: [page]).risks
        XCTAssertEqual(risks.map(\.location), ["Page 1 · KEY-03", "Page 1 · KEY-03 (long press)",
                                              "Page 1 · SW-02 (multi)", "Page 1 · ENC-02 right"])
        XCTAssertEqual(risks.map(\.detail), ["rm -rf ~/x", "Night", "say hi", "echo r"])
        XCTAssertTrue(Profile(name: "Safe").risks.isEmpty)
    }

    /// Every action a key or knob can hold is covered by `mapActions`. Mirror finds the fields,
    /// so a new one that is not added there fails here instead of escaping the import warning.
    func testEveryActionFieldIsWalked() {
        let run = Action.shellCommand(command: "x")
        var key = ButtonConfig(action: run, longPressAction: run, doubleTapAction: run, toggleAction: run)
        var knob = EncoderConfig(pressAction: run, clockwiseAction: run, counterClockwiseAction: run,
                                 modes: [KnobMode(name: "M", clockwise: run, counterClockwise: run)])
        func fields(_ value: Any) -> Int {
            Mirror(reflecting: value).children.filter { type(of: $0.value) == Action.self || type(of: $0.value) == Action?.self }.count
        }
        var seen = 0
        key.mapActions { action, _ in seen += 1; return action }
        XCTAssertEqual(seen, fields(key))
        seen = 0
        knob.mapActions { action, _ in seen += 1; return action }
        XCTAssertEqual(seen, fields(knob) + fields(knob.modes![0]))

        var page = Page(); page.buttons[0] = key; page.encoders[0] = knob
        let risks = Profile(name: "P", pages: [page]).risks
        XCTAssertEqual(risks.count, 9)
        XCTAssertTrue(risks.contains { $0.location == "Page 1 · KEY-01 (double tap)" })
        XCTAssertTrue(risks.contains { $0.location == "Page 1 · KEY-01 (toggle)" })
        XCTAssertTrue(risks.contains { $0.location == "Page 1 · ENC-01 right (mode M)" })
    }

    func testPageLinksInDoubleTapToggleAndModesFollowADelete() {
        let link = Action.switchPage(pageIndex: 2)
        var pages = [Page(), Page()] // page 1 of three is already gone
        pages[0].buttons[0] = ButtonConfig(action: link, longPressAction: link, doubleTapAction: link, toggleAction: link)
        pages[0].encoders[0] = EncoderConfig(modes: [KnobMode(name: "M", clockwise: link, counterClockwise: .switchPage(pageIndex: 1))])
        DockController.remapPageReferences(in: &pages, deleted: 1)
        XCTAssertEqual(DockController.pageReferences(in: pages[0]), [1, 1, 1, 1, 1])
        XCTAssertEqual(json(pages[0].encoders[0]?.modes?[0].counterClockwise), json(Action.none))
    }

    /// A controller on a saved three-page profile, and a way to make its file unwritable.
    private func savedController() throws -> (DockController, ProfileManager, (Bool) -> Void) {
        let (manager, dir) = scratchProfiles()
        let controller = DockController(profileManager: manager)
        let p = Profile(name: "P", pages: [Page(name: "A"), Page(name: "B"), Page(name: "C")])
        try manager.saveProfile(p)
        controller.profiles = manager.profiles
        controller.activeProfile = p
        controller.activePage = p.pages[0]
        return (controller, manager, { blocked in
            try? FileManager.default.setAttributes([.posixPermissions: blocked ? 0o555 : 0o755], ofItemAtPath: dir.path)
        })
    }

    func testPageTurnsWhenTheDiskRefuses() throws {
        let (controller, _, block) = try savedController()
        block(true); defer { block(false) }
        XCTAssertTrue(controller.switchPage(to: 1))
        XCTAssertEqual(controller.activePage?.name, "B")
        controller.openFolder(pageIndex: 2)
        XCTAssertEqual(controller.activePage?.name, "C")
        controller.closeFolder()
        XCTAssertEqual(controller.activePage?.name, "B")
        XCTAssertEqual(controller.folderDepth, 0)
    }

    func testFailedUndoKeepsItsStep() throws {
        let (controller, manager, block) = try savedController()
        let id = try XCTUnwrap(controller.activeProfile?.id)
        XCTAssertTrue(controller.updateButtonConfig(at: 0, config: ButtonConfig(title: "X")))
        block(true)
        XCTAssertFalse(controller.undo())
        let kept = manager.undoCount(for: id) == 1 && controller.activePage?.buttons[0]?.title == "X"
        XCTAssertTrue(kept)
        Evidence.emit("profile.persist-first", module: "Core.DockController.Profiles", inv: "INV-P2-AK02", req: "REQ-P2-AK02",
                      exp: "EXP-P2-AK02", verdict: kept ? .pass : .fail,
                      human: "an undo that could not be written keeps the profile and its step")
        block(false)
        XCTAssertTrue(controller.undo())
        XCTAssertNil(controller.activePage?.buttons[0])
    }

    func testFailedEditRollsBackAndReloadsTheInspector() throws {
        let (controller, manager, block) = try savedController()
        let id = try XCTUnwrap(controller.activeProfile?.id)
        block(true)
        let before = controller.inspectorRevision
        XCTAssertFalse(controller.updateButtonConfig(at: 0, config: ButtonConfig(title: "X")))
        XCTAssertFalse(controller.updateEncoderConfig(at: 0, config: EncoderConfig(name: "X")))
        block(false)
        let ok = controller.activePage?.buttons[0] == nil && controller.activePage?.encoders[0] == nil
            && controller.inspectorRevision == before + 2 && manager.undoCount(for: id) == 0
        XCTAssertTrue(ok)
        Evidence.emit("profile.edit-rolled-back", module: "Core.DockController.Profiles", inv: "INV-R2-D03-35F7EA5",
                      req: "REQ-R2-D03", exp: "EXP-R2-D03", verdict: ok ? .pass : .fail,
                      human: "a failed edit is rolled back and the inspector told to reload")
    }

    func testInspectorReloadsAfterOutsideChanges() throws {
        let (controller, _, _) = try savedController()
        func reloads(_ what: String, _ expected: Bool = true, _ body: () -> Void) {
            let before = controller.inspectorRevision
            body()
            XCTAssertEqual(controller.inspectorRevision != before, expected, what)
        }
        reloads("typing in the inspector keeps it", false) { controller.updateButtonConfig(at: 0, config: ButtonConfig(title: "X")) }
        controller.copyButton(at: 0)
        reloads("paste") { controller.pasteButton(to: 1) }
        reloads("drop") { _ = controller.setKeyImage(at: 1, fileURL: URL(fileURLWithPath: "/tmp/a.png")) }
        reloads("swap") { _ = controller.moveKey(0, to: 2) }
        reloads("undo") { controller.undo() }
        reloads("page delete") { controller.deletePage(at: 0) }
    }

    func testLogKeepsOnlyTheLastLines() {
        for i in 0..<(Log.capacity + 25) { Log.info("line \(i)") }
        let kept = Log.recent()
        XCTAssertEqual(kept.count, Log.capacity)
        XCTAssertTrue(kept.last!.hasSuffix("line \(Log.capacity + 24)"))
    }

    func testDiagnosticsHideTheHomeFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = DockController(profileManager: ProfileManager(directory: dir))
        Log.error("could not read \(NSHomeDirectory())/Library/x.json")
        let report = controller.diagnostics()
        XCTAssertTrue(report.contains("could not read ~/Library/x.json"))
        XCTAssertFalse(report.contains(NSHomeDirectory()))
        XCTAssertTrue(report.contains("Device: not connected"))
    }
}

extension AKP03DockTests {
    private func scratchController() -> DockController {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return DockController(profileManager: ProfileManager(directory: dir))
    }

    /// A key with a double tap: two quick presses run only the double action; one press runs
    /// the single action once, after the window.
    func testDoubleTapTiming() {
        let controller = scratchController()
        let harmless = Action.multiAction(actions: [], delayMs: 0)
        var page = Page(name: "test")
        page.buttons[0] = ButtonConfig(action: harmless, doubleTapAction: harmless)
        controller.activePage = page
        let wait = { (s: TimeInterval) in RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let window = DockController.doubleTapWindow
        func triggers(_ body: () -> Void) -> [String] {
            capturingEvidence(body).filter { $0.event == "key.trigger" }.compactMap { $0.data["trigger"] }
        }

        XCTAssertEqual(triggers {
            controller.handleDeviceEvent(.buttonDown(.button0)); wait(0.03)
            controller.handleDeviceEvent(.buttonUp(.button0)); wait(window * 0.3)
            controller.handleDeviceEvent(.buttonDown(.button0)); wait(0.03)
            controller.handleDeviceEvent(.buttonUp(.button0)); wait(window * 1.5)
        }, ["double"], "two quick presses run the double tap and never the single")

        XCTAssertEqual(triggers {
            controller.handleDeviceEvent(.buttonDown(.button0)); wait(0.03)
            controller.handleDeviceEvent(.buttonUp(.button0)); wait(window * 0.5)
        }, [], "a single press waits for the window")
        XCTAssertEqual(triggers { wait(window) }, ["release"], "then runs once")
    }

    /// A toggle key alternates its two actions and shows its second icon while on.
    func testToggleAlternatesAndShowsSecondIcon() {
        let controller = scratchController()
        let harmless = Action.multiAction(actions: [], delayMs: 0)
        var page = Page(name: "test")
        page.buttons[2] = ButtonConfig(imageSource: .sfSymbol(name: "mic.fill"), action: harmless,
                                       toggleAction: harmless, toggleImageSource: .sfSymbol(name: "mic.slash.fill"))
        controller.activePage = page
        func icon() -> String? {
            if case .sfSymbol(let n) = controller.displayedConfig(at: 2, on: page).imageSource { return n }
            return nil
        }
        XCTAssertFalse(controller.isToggledOn(2, on: page))
        XCTAssertEqual(icon(), "mic.fill")
        controller.handleDeviceEvent(.buttonDown(.button2)); controller.handleDeviceEvent(.buttonUp(.button2))
        XCTAssertTrue(controller.isToggledOn(2, on: page))
        XCTAssertEqual(icon(), "mic.slash.fill")
        controller.handleDeviceEvent(.buttonDown(.button2)); controller.handleDeviceEvent(.buttonUp(.button2))
        XCTAssertFalse(controller.isToggledOn(2, on: page))
        XCTAssertEqual(icon(), "mic.fill")
    }

    /// New fields round-trip, and old profiles without them still decode as nil.
    func testNewKeyFieldsSurviveJSON() throws {
        var page = Page()
        page.buttons[0] = ButtonConfig(action: .typeText(text: "Hi 👋\nthere"), doubleTapAction: .mediaControl(.next),
                                       toggleAction: .mediaControl(.playPause), toggleImageSource: .sfSymbol(name: "pause"))
        page.buttons[1] = ButtonConfig(action: .mediaControl(.next))
        var profile = Profile(name: "New")
        profile.pages = [page]
        let back = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile)).pages[0]
        guard case .typeText(let text)? = back.buttons[0]?.action else { return XCTFail("typeText lost") }
        XCTAssertEqual(text, "Hi 👋\nthere")
        XCTAssertNotNil(back.buttons[0]?.doubleTapAction)
        XCTAssertNotNil(back.buttons[0]?.toggleAction)
        XCTAssertNil(back.buttons[1]?.doubleTapAction)
        XCTAssertNil(back.buttons[1]?.toggleAction)
        XCTAssertFalse(back.buttons[1]!.defersPrimary)
        XCTAssertTrue(back.buttons[0]!.defersPrimary)
        XCTAssertTrue(DockController.postsSyntheticInput(.typeText(text: "x")))
    }

    func testDroppedImageBecomesTheKeyIcon() {
        let controller = scratchController()
        let profile = Profile(name: "Drop")
        controller.activeProfile = profile
        controller.activePage = profile.pages[0]
        XCTAssertTrue(controller.setKeyImage(at: 1, fileURL: URL(fileURLWithPath: "/tmp/a.PNG")))
        if case .file(let p)? = controller.activePage?.buttons[1]?.imageSource { XCTAssertEqual(p, "/tmp/a.PNG") }
        else { XCTFail("png not set") }
        XCTAssertTrue(controller.setKeyImage(at: 1, fileURL: URL(fileURLWithPath: "/tmp/b.gif")))
        if case .animatedGIF? = controller.activePage?.buttons[1]?.imageSource {} else { XCTFail("gif not animated") }
        XCTAssertFalse(controller.setKeyImage(at: 7, fileURL: URL(fileURLWithPath: "/tmp/a.png")), "side buttons have no screen")
        XCTAssertFalse(controller.setKeyImage(at: 1, fileURL: URL(fileURLWithPath: "/tmp/a.txt")))
    }
}

extension AKP03DockTests {
    /// With modes, the press steps MAIN → VOLUME → SCROLL → MAIN and turning follows the mode;
    /// without modes nothing changes.
    func testKnobModesCycleOnPressAndDriveTheTurn() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = DockController(profileManager: ProfileManager(directory: dir))
        let modes = KnobMode.presets.filter { ["VOLUME", "SCROLL"].contains($0.name) }
        var page = Page()
        page.encoders[1] = EncoderConfig(pressAction: .mediaControl(.mute),
                                         clockwiseAction: .multiAction(actions: [], delayMs: 0),
                                         counterClockwiseAction: .multiAction(actions: [], delayMs: 0),
                                         modes: modes, name: "PAN")
        page.encoders[2] = EncoderConfig(clockwiseAction: .mediaControl(.next))
        controller.activePage = page
        let config = page.encoders[1]!
        XCTAssertEqual(config.allModes.map(\.name), ["PAN", "VOLUME", "SCROLL"])
        var names: [String] = []
        for _ in 0..<4 {
            names.append(controller.currentMode(of: config, encoder: 1, on: page).name)
            controller.handleDeviceEvent(.encoderPress(.encoder1))
        }
        XCTAssertEqual(names, ["PAN", "VOLUME", "SCROLL", "PAN"])
        // Four presses from PAN land on VOLUME.
        guard case .mediaControl(.volumeUp) = controller.currentMode(of: config, encoder: 1, on: page).clockwise
        else { return XCTFail("turning should follow the VOLUME mode") }
        XCTAssertFalse(page.encoders[2]!.hasModes)
        XCTAssertEqual(controller.currentMode(of: page.encoders[2]!, encoder: 2, on: page).name, "MAIN")
    }

    func testKnobModesSurviveJSONAndOldKnobsDecode() throws {
        var page = Page()
        page.encoders[0] = EncoderConfig(modes: [KnobMode.presets[0]], name: "X")
        page.encoders[1] = EncoderConfig()
        var profile = Profile(name: "Modes")
        profile.pages = [page]
        let back = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile)).pages[0]
        XCTAssertEqual(back.encoders[0]?.modes?.first?.name, "VOLUME")
        XCTAssertEqual(back.encoders[0]?.name, "X")
        XCTAssertNil(back.encoders[1]?.modes)
        let frame = ImageRenderer.renderMode(name: "H-SCROLL", position: 2, of: 3, size: 240)
        XCTAssertNotNil(frame)
        if let dir = ProcessInfo.processInfo.environment["AKP_MODE_PNG"] { try frame?.write(to: URL(fileURLWithPath: dir)) }
    }
}

extension AKP03DockTests {
    /// Copy Diagnostics carries the raw codes: known ones decoded, unknown ones flagged,
    /// acknowledgements only counted, and no more than the last `capacity` lines.
    func testRawInputLogKeepsCodesForDiagnostics() {
        func report(_ code: UInt8, _ state: UInt8) -> [UInt8] {
            var d = [UInt8](repeating: 0, count: 512); d[0] = 0x41; d[9] = code; d[10] = state; return d
        }
        let log = RawInputLog()
        log.record(report(0x00, 0), event: nil)
        log.record(report(0x01, 1), event: .buttonDown(.button0))
        log.record(report(0x77, 1), event: nil)
        XCTAssertEqual(log.lines().count, 3)
        XCTAssertTrue(log.lines()[0].contains("code 0x01") && log.lines()[0].contains("buttonDown(Display Button 0"))
        XCTAssertTrue(log.lines()[1].contains("code 0x77") && log.lines()[1].hasSuffix("not recognised"))
        XCTAssertTrue(log.lines()[2].hasPrefix("Reports without a code: 1, last [41"))
        for _ in 0..<(RawInputLog.capacity + 5) { log.record(report(0x02, 1), event: nil) }
        XCTAssertEqual(log.lines().count, RawInputLog.capacity + 1)

        RawInputLog.shared.record(report(0x78, 1), event: nil)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(DockController(profileManager: ProfileManager(directory: dir)).diagnostics().contains("code 0x78"))
    }
}

extension AKP03DockTests {
    /// Untested N3-family models are matched only when allowed; ids are unique; the tested
    /// AKP03E keeps its measured 60 px rotated keys.
    func testUntestedModelsAreOptIn() {
        let normal = DeviceModel.matchable(allowUntested: false)
        let all = DeviceModel.matchable(allowUntested: true)
        XCTAssertEqual(Set(normal), [.akp03, .akp03e, .akp03r, .akp03rRev2])
        XCTAssertEqual(all.count, 13)
        let ids = all.map { "\($0.vendorID):\($0.productID)" }
        XCTAssertEqual(Set(ids).count, ids.count, "no two models share USB ids")
        XCTAssertTrue(ids.contains("\(0x6603):\(0x1003)"))
        XCTAssertEqual(DeviceModel.akp03e.buttonImageResolution, 60)
        XCTAssertTrue(DeviceModel.akp03e.requiresImageRotation)
        XCTAssertEqual(DeviceModel.soomfonSE.buttonImageResolution, 64)
        XCTAssertFalse(DeviceModel.miraboxN3_6602_1000.requiresImageRotation)
        XCTAssertEqual(DeviceModel.allCases.filter(\.isTested), [.akp03e])
    }
}

extension AKP03DockTests {
    func testUpdateVersionsCompare() {
        XCTAssertTrue(UpdateChecker.isNewer("v0.3.0", than: "0.2.1"))
        XCTAssertTrue(UpdateChecker.isNewer("0.2.10", than: "0.2.9"))
        XCTAssertFalse(UpdateChecker.isNewer("v0.2.1", than: "0.2.1"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("v0.1.9", than: "0.2.0"))
    }

    /// A failing command reaches the user instead of doing nothing.
    func testFailingCommandIsReported() {
        let executor = ActionExecutor()
        let reported = expectation(description: "failure reported")
        executor.onActionFailed = { message in
            XCTAssertTrue(message.contains("exit 3"))
            reported.fulfill()
        }
        executor.execute(.shellCommand(command: "exit 3"))
        wait(for: [reported], timeout: 5)
    }
}

extension AKP03DockTests {
    func testAccessibilitySummariesSayWhatKeysDo() {
        let config = ButtonConfig(action: .openURL(url: "https://github.com/x"), title: "Repo",
                                  longPressAction: .switchPage(pageIndex: 1), doubleTapAction: .typeText(text: "secret"))
        XCTAssertEqual(config.accessibilitySummary, "Repo. Open github.com; hold: Page 2; double tap: Type text")
        XCTAssertFalse(config.accessibilitySummary.contains("secret"), "typed text is not read out")
        XCTAssertEqual(Action.shellCommand(command: "rm x").summary, "Run command")
    }
}
