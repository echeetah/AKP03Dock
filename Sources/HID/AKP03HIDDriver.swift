// <module id="HID.AKP03HIDDriver" version="1.1.0" domain="DOM-HID" layer="LAY-IO">
//   <purpose>Owns the IOKit HID connection to the deck: matching, seizing, keep-alive, input reports, image and command upload.</purpose>
//   <context>Device callbacks arrive on the main run loop; onDeviceConnected/onDeviceDisconnected are delivered on main. A seized device must be closed on removal or it cannot be re-seized on reconnect.</context>
//   <map>
//     <symbol name="HIDError">Errors that can occur during USB HID communication with the AKP03</symbol>
//     <symbol name="AKP03HIDDriver">Main USB HID driver for AJAZZ AKP03 devices using macOS IOKit</symbol>
//     <symbol name="AKP03HIDDriver.start">Start scanning for AKP03 devices. Supports hot-plug</symbol>
//     <symbol name="AKP03HIDDriver.stop">Stop scanning and disconnect from any connected device</symbol>
//     <symbol name="AKP03HIDDriver.setMode">Set the device mode. Must be called on some devices before initialization</symbol>
//     <symbol name="AKP03HIDDriver.initialize">Send the initialize/discovery command to the device</symbol>
//     <symbol name="AKP03HIDDriver.setBrightness">Set the display brightness</symbol>
//     <symbol name="AKP03HIDDriver.setButtonImage">Set a button's display image</symbol>
//     <symbol name="AKP03HIDDriver.clearButton">Clear a single button's image</symbol>
//     <symbol name="AKP03HIDDriver.clearAllButtons">Clear all button images</symbol>
//     <symbol name="AKP03HIDDriver.flush">Flush/commit pending image updates to the display</symbol>
//     <symbol name="AKP03HIDDriver.setBootLogo">Write a custom boot logo to the device's internal memory</symbol>
//     <symbol name="AKP03HIDDriver.sendKeepAlive">Send a keep-alive heartbeat to prevent device sleep</symbol>
//     <symbol name="AKP03HIDDriver.getFirmwareVersion">Query the device's firmware version string</symbol>
//     <symbol name="AKP03HIDDriver.sleep">Put the device to sleep</symbol>
//     <symbol name="AKP03HIDDriver.shutdown">Shutdown the device (clear + sleep)</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — raw input reports in the evidence log for hardware runs]</changes>
// </module>

import Foundation
import IOKit
import IOKit.hid

// MARK: - HID Errors

/// Errors that can occur during USB HID communication with the AKP03.
public enum HIDError: Error, LocalizedError {
    case notConnected
    case deviceNotFound
    case reportFailed(IOReturn)
    case invalidResponse
    case timeout
    
    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Device is not connected."
        case .deviceNotFound:
            return "No AKP03 device found."
        case .reportFailed(let code):
            return "HID report failed (IOReturn: \(String(format: "0x%08X", code)))."
        case .invalidResponse:
            return "Invalid response from device."
        case .timeout:
            return "Communication timeout."
        }
    }
}

// MARK: - AKP03 HID Driver

/// Main USB HID driver for AJAZZ AKP03 devices using macOS IOKit.
///
/// This driver handles:
/// - Device discovery and hot-plug via IOHIDManager
/// - Sending output reports (images, brightness, commands)
/// - Receiving input reports (button presses, encoder rotations)
/// - Reading feature reports (firmware version)
///
/// Usage:
/// ```swift
/// let driver = AKP03HIDDriver()
/// driver.onDeviceConnected = { model in Log.info("Connected: \(model)") }
/// driver.onEvent = { event in Log.info("Event: \(event)") }
/// driver.start()
/// ```
public class AKP03HIDDriver {
    
    // MARK: - Callbacks
    
    /// Called on main thread when a compatible AKP03 device is connected.
    public var onDeviceConnected: ((DeviceModel) -> Void)?

    /// Also look for the N3-family models nobody has checked on hardware here. Set before
    /// `start()`; changing it takes a restart of the driver.
    public var allowUntestedDevices = false
    
    /// Called on main thread when the device is disconnected.
    public var onDeviceDisconnected: (() -> Void)?
    
    /// Called on main thread when a device event is received.
    public var onEvent: ((DeviceEvent) -> Void)?

    /// Called on the main thread with the raw action code of every non-empty input report,
    /// before it is interpreted. Purely for diagnostics: the mapping from action code to
    /// physical knob/button is reverse-engineered, so this is how you check it against real
    /// hardware without trusting `AKP03Protocol.parseInputReport`. Leave nil in normal use.
    public var onRawActionCode: ((UInt8) -> Void)?
    
    // MARK: - State

    /// Whether a device is currently connected.
    ///
    /// Backed by `_isConnected`, which is written from the HID callback thread and
    /// read from arbitrary threads (e.g. `DockController`'s render queue). Guarded by `stateLock`.
    public var isConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isConnected
    }

    /// The detected device model (nil if not connected).
    ///
    /// Backed by `_detectedModel`. See `isConnected` for the thread-safety note.
    public var detectedModel: DeviceModel? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _detectedModel
    }

    // MARK: - Private Properties

    private var hidManager: IOHIDManager?

    /// Guards `_connectedDevice`, `_isConnected`, `_detectedModel`, and `isRunning`, all of
    /// which are written from the HID callback thread (running on `hidQueue`'s run loop) and
    /// read from arbitrary threads via the driver's public API (`sendReport`, `getFeatureReport`,
    /// `isConnected`, `detectedModel`, `start`, etc).
    private let stateLock = NSLock()
    private var _connectedDevice: IOHIDDevice?
    private var _isConnected: Bool = false
    private var _detectedModel: DeviceModel?

    /// Whether `start()` has already spun up a HID manager + run loop that hasn't been `stop()`-ed yet.
    private var isRunning: Bool = false

    /// Serializes *sequences* of output reports, not just individual writes.
    ///
    /// Setting one button image is not a single report — it is a `BAT` announce packet
    /// followed by N 1024-byte data chunks that the firmware reassembles in arrival order.
    /// Three different queues push images concurrently (`DockController.renderQueue`,
    /// `WidgetEngine`'s timer queue, and `GIFAnimator`'s timer queue), so without this lock
    /// two transfers can interleave their chunks and the device reassembles a corrupt JPEG
    /// — which shows up as a garbled or half-drawn key.
    ///
    /// Recursive because some commands are composed of others (`clearAllButtons` calls
    /// `flush`), which would self-deadlock a plain `NSLock`.
    private let ioLock = NSRecursiveLock()

    /// Installed while a command is waiting for the device to acknowledge it. Called from the
    /// HID input callback with every raw report, and cleared once satisfied or timed out.
    /// Guarded by `ackLock` because the waiter is installed from a caller's thread and invoked
    /// from the HID callback thread.
    private var ackWaiter: (([UInt8]) -> Void)?
    private let ackLock = NSLock()

    /// Pairs each raw report into a press or a release — the device uses the same action code
    /// for both. Only touched from the HID input callback thread.
    private var eventPairer = InputEventPairer()

    /// Buffer for receiving input reports from the device
    private let inputReportBufferSize = 1024
    private var inputBuffer: UnsafeMutablePointer<UInt8>

    /// Background queue for HID operations
    /// The run loop the HID manager is scheduled on. Written on `hidQueue` inside `start()`
    /// and read by `stop()` from an arbitrary thread, so it is guarded by `stateLock`.
    private var hidRunLoop: CFRunLoop?
    private let hidQueue = DispatchQueue(label: "com.akp03dock.hid", qos: .userInitiated)
    
    // MARK: - Initialization
    
    public init() {
        inputBuffer = .allocate(capacity: inputReportBufferSize)
        inputBuffer.initialize(repeating: 0, count: inputReportBufferSize)
    }
    
    deinit {
        stop()
        inputBuffer.deinitialize(count: inputReportBufferSize)
        inputBuffer.deallocate()
    }
    
    // MARK: - Lifecycle
    
    /// Start scanning for AKP03 devices. Supports hot-plug.
    ///
    /// This runs the HID manager on a background thread's RunLoop.
    /// Device callbacks are dispatched to the main thread.
    ///
    /// Calling `start()` while already started is a no-op — this avoids orphaning a
    /// previous `IOHIDManager` + run loop (which would otherwise leak, since nothing
    /// would ever stop it once `hidManager` is overwritten by the new call).
    public func start() {
        stateLock.lock()
        if isRunning {
            stateLock.unlock()
            return
        }
        isRunning = true
        stateLock.unlock()

        hidQueue.async { [weak self] in
            guard let self = self else { return }
            self.setupHIDManager()
            self.stateLock.lock()
            // `stop()` may have been called before this block got scheduled. If so, don't
            // start a run loop nobody will ever stop — bail out and let `stop()`'s cleanup
            // (which already ran) stand.
            let stillRunning = self.isRunning
            if stillRunning { self.hidRunLoop = CFRunLoopGetCurrent() }
            self.stateLock.unlock()
            guard stillRunning else { return }
            CFRunLoopRun()
        }
    }

    /// Stop scanning and disconnect from any connected device.
    public func stop() {
        stopKeepAlive()
        stateLock.lock()
        isRunning = false
        let deviceToClose = _connectedDevice
        _connectedDevice = nil
        _isConnected = false
        _detectedModel = nil
        let runLoopToStop = hidRunLoop
        hidRunLoop = nil
        stateLock.unlock()

        if let rl = runLoopToStop {
            CFRunLoopStop(rl)
        }

        // Close the seized device handle so the device isn't left seized after we stop.
        if let device = deviceToClose {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        if let manager = hidManager {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            hidManager = nil
        }
    }
    
    // MARK: - HID Manager Setup
    
    private func setupHIDManager() {
        hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        guard let manager = hidManager else { return }
        
        // Match all known AKP03 VID/PID combinations
        let matchingCriteria: [[String: Any]] = DeviceModel.matchable(allowUntested: allowUntestedDevices).map { model in
            [
                kIOHIDVendorIDKey as String: model.vendorID,
                kIOHIDProductIDKey as String: model.productID,
            ]
        }
        
        IOHIDManagerSetDeviceMatchingMultiple(manager, matchingCriteria as CFArray)
        
        let context = Unmanaged.passUnretained(self).toOpaque()
        
        // Device connected
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let ctx = context else { return }
            let driver = Unmanaged<AKP03HIDDriver>.fromOpaque(ctx).takeUnretainedValue()
            driver.handleDeviceConnected(device)
        }, context)
        
        // Device removed
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let ctx = context else { return }
            let driver = Unmanaged<AKP03HIDDriver>.fromOpaque(ctx).takeUnretainedValue()
            driver.handleDeviceDisconnected(device)
        }, context)
        
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            Log.error("[AKP03] Failed to open HID Manager: \(String(format: "0x%08X", result))")
        }
    }
    
    // MARK: - Device Callbacks
    
    private func handleDeviceConnected(_ device: IOHIDDevice) {
        stateLock.lock()
        let alreadyConnected = _isConnected
        stateLock.unlock()
        guard !alreadyConnected else { return }

        guard let vendorID = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int,
              let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int else {
            return
        }
        
        let usagePage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int ?? 0
        let usageId = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int ?? 0
        
        // Use 0xFFA0 based on the device's actual usage page
        if usagePage != 0xFFA0 {
            return
        }
        if usageId != 1 {
            return
        }
        
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            Log.error("[AKP03] Failed to open device: \(String(format: "0x%08X", result))")
            return
        }

        Log.info("[AKP03] Found interface: Vendor 0x\(String(format:"%04X", vendorID)), Product 0x\(String(format:"%04X", productID)), UsagePage: 0x\(String(format:"%X", usagePage)), Usage: \(usageId)")

        guard let model = DeviceModel.matchable(allowUntested: allowUntestedDevices)
                .first(where: { $0.vendorID == vendorID && $0.productID == productID }) else {
            // We opened the device but it's not a model we recognize — close it again
            // so we don't leave it seized for nothing.
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            return
        }

        stateLock.lock()
        _connectedDevice = device
        _isConnected = true
        _detectedModel = model
        stateLock.unlock()

        // Drop any half-finished press/release pairing from a previous connection.
        eventPairer.reset()

        // Register input report callback
        let context = Unmanaged.passUnretained(self).toOpaque()
        
        // IMPORTANT: The device will HANG if we don't drain the input reports by scheduling it on a RunLoop.
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        
        IOHIDDeviceRegisterInputReportCallback(
            device, inputBuffer, inputReportBufferSize,
            { context, _, _, _, _, report, reportLength in
                guard let ctx = context else { return }
                let driver = Unmanaged<AKP03HIDDriver>.fromOpaque(ctx).takeUnretainedValue()
                driver.handleInputReport(report: report, length: reportLength)
            },
            context
        )
        
        startKeepAlive()

        DispatchQueue.main.async { [weak self] in
            self?.onDeviceConnected?(model)
        }
    }
    
    private func handleDeviceDisconnected(_ device: IOHIDDevice) {
        stateLock.lock()
        guard _connectedDevice != nil else {
            stateLock.unlock()
            return
        }
        _connectedDevice = nil
        _isConnected = false
        _detectedModel = nil
        stateLock.unlock()

        stopKeepAlive()

        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Release the seized device handle so it isn't left open/seized after disconnect,
        // which would prevent re-seizing it cleanly on reconnect.
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))

        DispatchQueue.main.async { [weak self] in
            self?.onDeviceDisconnected?()
        }
    }
    
    private func handleInputReport(report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        let data = Array(UnsafeBufferPointer(start: report, count: length))

        // Diagnostics only (a sink is set for hardware runs): every input report as it arrived,
        // before pairing, so firmware behaviour — what it sends while asleep, whether a release
        // goes missing on wake — is visible in the log rather than inferred.
        if Evidence.currentSink != nil {
            Evidence.emit("hid.raw", module: "HID.AKP03HIDDriver", inv: "", req: "", exp: "", verdict: .info,
                          data: ["head": data.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " "),
                                 "code": data.count > 9 ? String(format: "0x%02X", data[9]) : "-"],
                          human: "raw input report")
        }

        ackLock.lock()
        let waiter = ackWaiter
        ackLock.unlock()
        waiter?(data)

        if let rawHandler = onRawActionCode, let code = AKP03Protocol.rawActionCode(data) {
            DispatchQueue.main.async { rawHandler(code) }
        }

        if let event = eventPairer.event(from: data) {
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(event)
            }
        }
    }
    
    // MARK: - Low-Level Communication

    /// Returns a consistent snapshot of the currently connected device (or nil), safe to
    /// call from any thread. `sendReport`/`getFeatureReport` are synchronous and can be
    /// invoked from arbitrary queues (e.g. `DockController`'s render queue or the main
    /// thread), so this must not read `_connectedDevice`/`_isConnected` independently —
    /// that could race against the HID callback thread updating them mid-read.
    private func currentDevice() -> IOHIDDevice? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isConnected ? _connectedDevice : nil
    }

    /// Send an output HID report to the device.
    /// - Parameter data: Full report data including report ID byte at index 0.
    /// - Throws: `HIDError` if device is not connected or report fails.
    private func sendReport(_ data: [UInt8]) throws {
        guard !data.isEmpty else { throw HIDError.invalidResponse }
        guard let device = currentDevice() else {
            throw HIDError.notConnected
        }
        
        // On macOS IOKit, if Report ID is 0, we must strip it from the payload
        let reportId = data[0]
        let hasReportId = (reportId != 0x00) // Usually 0x00 means unnumbered reports
        
        let payloadOffset = hasReportId ? 0 : 1
        
        let result = data.withUnsafeBufferPointer { buffer in
            IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeOutput,
                CFIndex(reportId),
                buffer.baseAddress!.advanced(by: payloadOffset),
                buffer.count - payloadOffset
            )
        }
        
        if result != kIOReturnSuccess {
            throw HIDError.reportFailed(result)
        }
    }
    
    /// Read a feature report from the device.
    /// - Parameters:
    ///   - reportID: The feature report ID to request.
    ///   - length: Expected report length.
    /// - Returns: The raw response bytes.
    private func getFeatureReport(reportID: UInt8, length: Int) throws -> [UInt8] {
        guard let device = currentDevice() else {
            throw HIDError.notConnected
        }
        
        var buffer = [UInt8](repeating: 0, count: length)
        buffer[0] = reportID
        var reportLength = CFIndex(length)
        
        let result = IOHIDDeviceGetReport(
            device,
            kIOHIDReportTypeFeature,
            CFIndex(reportID),
            &buffer,
            &reportLength
        )
        
        if result != kIOReturnSuccess {
            throw HIDError.reportFailed(result)
        }
        
        return Array(buffer.prefix(Int(reportLength)))
    }
    
    // MARK: - Public Commands
    
    /// Set the device mode. Must be called on some devices before initialization.
    public func setMode(_ mode: UInt8) throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.setModePacket(mode: mode))
    }
    
    /// Send the initialize/discovery command to the device.
    public func initialize() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.keepAlivePacket())
        try sendReport(AKP03Protocol.initializePacket())
        try sendReport(AKP03Protocol.initializeBrightnessPacket())
    }
    
    /// Set the display brightness.
    /// - Parameter level: Brightness percentage, 0–100.
    public func setBrightness(_ level: UInt8) throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.brightnessPacket(level: level))
    }
    
    /// Set a button's display image.
    /// - Parameters:
    ///   - buttonIndex: 0-indexed button index (0–5 for display buttons).
    ///   - jpegData: JPEG-encoded image data (use `ImageEncoder` to prepare).
    public func setButtonImage(_ buttonIndex: UInt8, jpegData: Data) throws {
        ioLock.lock(); defer { ioLock.unlock() }
        let keyID = buttonIndex + 1  // Protocol uses 1-indexed
        let packets = AKP03Protocol.setButtonImagePackets(keyIndex: keyID, jpegData: jpegData)
        for packet in packets {
            try sendReport(packet)
        }
    }
    
    /// Clear a single button's image.
    /// - Parameter buttonIndex: 0-indexed button index.
    public func clearButton(_ buttonIndex: UInt8) throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.clearButtonImagePacket(keyIndex: buttonIndex + 1))
    }
    
    /// Clear all button images.
    public func clearAllButtons() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.clearAllPacket())
        try flush()  // V2 requires flush after clear-all
    }
    
    /// Flush/commit pending image updates to the display.
    public func flush() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.flushPacket())
    }
    
    /// Write a custom boot logo to the device's internal memory.
    /// - Parameter jpegData: JPEG-encoded logo image (240×320, rotated — use `ImageEncoder.encodeBootLogo`).
    /// Write a custom boot logo to the device's internal memory and wait for the device to
    /// acknowledge it.
    ///
    /// The ACK matters here more than for other commands: the logo is written to internal
    /// flash, the transfer is far larger than a key image, and a silent failure isn't visible
    /// until the next time the device boots. Throws `HIDError.timeout` if no `ACK OK` arrives.
    /// - Parameter jpegData: JPEG-encoded logo (240x320, rotated — use `ImageEncoder.encodeBootLogo`).
    public func setBootLogo(jpegData: Data) throws {
        ioLock.lock(); defer { ioLock.unlock() }

        let ackReceived = DispatchSemaphore(value: 0)
        ackLock.lock()
        ackWaiter = { data in
            if AKP03Protocol.isACKOK(data) { ackReceived.signal() }
        }
        ackLock.unlock()
        defer {
            ackLock.lock()
            ackWaiter = nil
            ackLock.unlock()
        }

        for packet in AKP03Protocol.setBootLogoPackets(jpegData: jpegData) {
            try sendReport(packet)
        }

        // Generous timeout: this writes to internal flash, which is slow.
        if ackReceived.wait(timeout: .now() + 5.0) == .timedOut {
            throw HIDError.timeout
        }
    }

    // MARK: - Keep-Alive

    /// Heartbeat timer, started on connect and stopped on disconnect. Guarded by `stateLock`.
    private var keepAliveTimer: DispatchSourceTimer?

    /// Interval between heartbeats. Comfortably below any plausible firmware idle timeout,
    /// and cheap — one 1025-byte report.
    private static let keepAliveInterval: TimeInterval = 20.0

    /// Starts sending periodic keep-alive heartbeats so the firmware does not decide the host
    /// has gone away and blank the panel during a long idle period. `sendKeepAlive()` existed
    /// for a long time without anything ever calling it.
    private func startKeepAlive() {
        stateLock.lock(); defer { stateLock.unlock() }
        guard keepAliveTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: hidQueue)
        timer.schedule(deadline: .now() + Self.keepAliveInterval,
                       repeating: Self.keepAliveInterval)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            // Failure here just means the device went away; the removal callback handles that.
            try? self.sendKeepAlive()
        }
        timer.resume()
        keepAliveTimer = timer
    }

    private func stopKeepAlive() {
        stateLock.lock()
        let timer = keepAliveTimer
        keepAliveTimer = nil
        stateLock.unlock()
        timer?.cancel()
    }
    
    /// Send a keep-alive heartbeat to prevent device sleep.
    public func sendKeepAlive() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.keepAlivePacket())
    }
    
    /// Query the device's firmware version string.
    /// - Returns: Firmware version string (e.g., "2.10.179").
    public func getFirmwareVersion() throws -> String {
        let response = try getFeatureReport(reportID: AKP03Protocol.featureReportIDVersion, length: 64)
        return AKP03Protocol.parseFirmwareVersion(from: response) ?? "Unknown"
    }
    
    /// Put the device to sleep.
    public func sleep() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        try sendReport(AKP03Protocol.sleepPacket())
    }
    
    /// Shutdown the device (clear + sleep).
    public func shutdown() throws {
        ioLock.lock(); defer { ioLock.unlock() }
        for packet in AKP03Protocol.shutdownPackets() {
            try sendReport(packet)
        }
    }
}
