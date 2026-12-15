// <module id="HID.AKP03Protocol" version="1.0.0" domain="DOM-HID" layer="LAY-MODEL">
//   <purpose>Packet framing and command bytes of the AKP03 protocol, and decoding of input reports into device events.</purpose>
//   <context>Commands start with the CRT header after report id 0; the input action code is byte 9. Constants were measured on hardware and agree with the independent ajazz-sdk.</context>
//   <map>
//     <symbol name="AKP03Protocol">Implements the AKP03 HID protocol — packet construction and input report parsing</symbol>
//     <symbol name="AKP03Protocol.initializePacket">Initialize/discover the device. Command: "DIS"</symbol>
//     <symbol name="AKP03Protocol.initializeBrightnessPacket">V2/V3 required LIG padding after initialize</symbol>
//     <symbol name="AKP03Protocol.brightnessPacket">Set screen brightness. Command: "LIG"</symbol>
//     <symbol name="AKP03Protocol.setModePacket">Set device mode (some devices require this before initialization). Command: "MOD"</symbol>
//     <symbol name="AKP03Protocol.keepAlivePacket">Keep-alive heartbeat. Command: "CONNECT"</symbol>
//     <symbol name="AKP03Protocol.sleepPacket">Put device to sleep. Command: "HAN"</symbol>
//     <symbol name="AKP03Protocol.shutdownPackets">Shutdown device. Returns two packets to send sequentially: "CLE\0\0DC" then "HAN"</symbol>
//     <symbol name="AKP03Protocol.clearButtonImagePacket">Clear a specific button's image. Command: "CLE"</symbol>
//     <symbol name="AKP03Protocol.clearAllPacket">Clear all button images. Sends clear with key ID = 0xFF</symbol>
//     <symbol name="AKP03Protocol.flushPacket">Flush/commit pending image changes to display. Command: "STP"</symbol>
//     <symbol name="AKP03Protocol.imageAnnouncePacket">Announce an upcoming button image transfer. Command: "BAT"</symbol>
//     <symbol name="AKP03Protocol.logoAnnouncePacket">Announce an upcoming boot logo image transfer. Command: "LOG" (V2 API)</symbol>
//     <symbol name="AKP03Protocol.imageDataChunks">Split JPEG data into 1025-byte HID report chunks</symbol>
//     <symbol name="AKP03Protocol.setButtonImagePackets">Build all packets needed to set a button image (announce + chunks)</symbol>
//     <symbol name="AKP03Protocol.setBootLogoPackets">Build all packets needed to set the boot logo</symbol>
//     <symbol name="AKP03Protocol.rawActionCode">Extracts the raw action code from an input report without interpreting it, or nil for</symbol>
//     <symbol name="AKP03Protocol.parseInputReport">Parse a raw input report into a high-level DeviceEvent</symbol>
//     <symbol name="AKP03Protocol.event">Stateless mapping from an action code to the event it denotes. See</symbol>
//     <symbol name="AKP03Protocol.parseFirmwareVersion">Parse a firmware version string from a feature report response</symbol>
//     <symbol name="AKP03Protocol.isACKOK">Check if a response from the device is an ACK OK</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation

// MARK: - AKP03 HID Protocol
//
// Implements the reverse-engineered USB HID protocol for AJAZZ AKP03 devices.
// All packets use a 6-byte header "CRT" prefix and are zero-padded to 1025 bytes (V2 API).
//
// Reference: https://github.com/mishamyrt/ajazz-sdk

/// Implements the AKP03 HID protocol — packet construction and input report parsing.
///
/// Every command sent to the device follows this structure:
/// ```
/// [0x00, 0x43, 0x52, 0x54, 0x00, 0x00, ...command..., 0x00 padding...]
///  │      └──────────────┘                              └────────────┘
///  │       ASCII "CRT"                                  Zero-padded to 1025 bytes
///  └── HID Report ID (always 0)
/// ```
public enum AKP03Protocol {
    
    // MARK: - Constants
    
    /// Standard request header: Report ID (0x00) + "CRT" magic + two zero bytes
    public static let reportHeader: [UInt8] = [0x00, 0x43, 0x52, 0x54, 0x00, 0x00]
    
    /// Total output report size for V2 API devices (1 byte report ID + 1024 payload)
    public static let v2PacketSize = 1025
    
    /// Payload size (excluding report ID byte)
    public static let v2PayloadSize = 1024
    
    /// Input report size from device
    public static let inputReportSize = 512
    
    /// Feature report ID for firmware version query
    public static let featureReportIDVersion: UInt8 = 0x01
    
    /// ACK OK response bytes: "ACK\0\0OK"
    public static let responseACKOK: [UInt8] = [0x41, 0x43, 0x4B, 0x00, 0x00, 0x4F, 0x4B]
    
    /// Offset in input report where the action code lives
    private static let inputActionCodeOffset = 9
    
    // MARK: - Packet Builder
    
    /// Builds a full 1025-byte packet from a command payload, prefixed with the CRT header.
    private static func buildPacket(_ payload: [UInt8]) -> [UInt8] {
        var packet = reportHeader
        packet.append(contentsOf: payload)
        // Zero-pad to full packet size
        if packet.count < v2PacketSize {
            packet.append(contentsOf: [UInt8](repeating: 0, count: v2PacketSize - packet.count))
        }
        return packet
    }
    
    // MARK: - Command Packets
    
    /// Initialize/discover the device. Command: "DIS"
    public static func initializePacket() -> [UInt8] {
        buildPacket([0x44, 0x49, 0x53])
    }
    
    /// V2/V3 required LIG padding after initialize.
    public static func initializeBrightnessPacket() -> [UInt8] {
        buildPacket([0x4C, 0x49, 0x47, 0x00, 0x00, 0x00, 0x00])
    }
    
    /// Set screen brightness. Command: "LIG"
    /// - Parameter level: Brightness percentage, 0–100.
    public static func brightnessPacket(level: UInt8) -> [UInt8] {
        let clamped = min(level, 100)
        return buildPacket([0x4C, 0x49, 0x47, 0x00, 0x00, clamped])
    }
    
    /// Set device mode (some devices require this before initialization). Command: "MOD"
    public static func setModePacket(mode: UInt8) -> [UInt8] {
        buildPacket([0x4D, 0x4F, 0x44, 0x00, 0x00, 0x30 + mode])
    }
    
    /// Keep-alive heartbeat. Command: "CONNECT"
    public static func keepAlivePacket() -> [UInt8] {
        buildPacket([0x43, 0x4F, 0x4E, 0x4E, 0x45, 0x43, 0x54])
    }
    
    /// Put device to sleep. Command: "HAN"
    public static func sleepPacket() -> [UInt8] {
        buildPacket([0x48, 0x41, 0x4E])
    }
    
    /// Shutdown device. Returns two packets to send sequentially: "CLE\0\0DC" then "HAN".
    public static func shutdownPackets() -> [[UInt8]] {
        [
            buildPacket([0x43, 0x4C, 0x45, 0x00, 0x00, 0x44, 0x43]),
            sleepPacket()
        ]
    }
    
    /// Clear a specific button's image. Command: "CLE"
    /// - Parameter keyIndex: 1-indexed key ID (protocol-level).
    public static func clearButtonImagePacket(keyIndex: UInt8) -> [UInt8] {
        return buildPacket([0x43, 0x4C, 0x45, 0x00, 0x00, 0x00, keyIndex])
    }
    
    /// Clear all button images. Sends clear with key ID = 0xFF.
    /// Must be followed by a flush packet on V2 devices.
    public static func clearAllPacket() -> [UInt8] {
        clearButtonImagePacket(keyIndex: 0xFF)
    }
    
    /// Flush/commit pending image changes to display. Command: "STP"
    public static func flushPacket() -> [UInt8] {
        buildPacket([0x53, 0x54, 0x50])
    }
    
    /// Announce an upcoming button image transfer. Command: "BAT"
    /// - Parameters:
    ///   - jpegLength: Total byte count of the JPEG data to follow.
    ///   - keyIndex: 1-indexed target key ID.
    public static func imageAnnouncePacket(jpegLength: Int, keyIndex: UInt8) -> [UInt8] {
        let lenHi = UInt8((jpegLength >> 8) & 0xFF)
        let lenLo = UInt8(jpegLength & 0xFF)
        return buildPacket([0x42, 0x41, 0x54, 0x00, 0x00, lenHi, lenLo, keyIndex])
    }
    
    /// Announce an upcoming boot logo image transfer. Command: "LOG" (V2 API)
    /// - Parameter jpegLength: Total byte count of the JPEG logo data.
    public static func logoAnnouncePacket(jpegLength: Int) -> [UInt8] {
        let lenHi = UInt8((jpegLength >> 8) & 0xFF)
        let lenLo = UInt8(jpegLength & 0xFF)
        return buildPacket([0x4C, 0x4F, 0x47, 0x00, 0x00, lenHi, lenLo])
    }
    
    // MARK: - Image Data Chunking
    
    /// Split JPEG data into 1025-byte HID report chunks.
    ///
    /// Each chunk: `[0x00 (report ID), ...up to 1024 bytes of JPEG data..., 0x00 padding...]`
    /// - Parameter jpegData: The full JPEG-encoded image data.
    /// - Returns: Array of report-sized byte arrays ready to send.
    public static func imageDataChunks(jpegData: Data) -> [[UInt8]] {
        var chunks: [[UInt8]] = []
        var offset = 0
        let total = jpegData.count
        
        while offset < total {
            let remaining = total - offset
            let chunkSize = min(remaining, v2PayloadSize)
            
            var packet = [UInt8](repeating: 0, count: v2PacketSize)
            packet[0] = 0x00 // Report ID
            packet.withUnsafeMutableBytes { bufferPtr in
                let dest = bufferPtr.baseAddress!.advanced(by: 1)
                jpegData.copyBytes(to: dest.assumingMemoryBound(to: UInt8.self),
                                   from: offset..<(offset + chunkSize))
            }
            
            chunks.append(packet)
            offset += chunkSize
        }
        
        return chunks
    }
    
    // MARK: - High-Level Transfer Helpers
    
    /// Build all packets needed to set a button image (announce + chunks).
    /// - Parameters:
    ///   - keyIndex: 1-indexed key ID.
    ///   - jpegData: The JPEG-encoded button image.
    /// - Returns: Array of packets to send sequentially.
    public static func setButtonImagePackets(keyIndex: UInt8, jpegData: Data) -> [[UInt8]] {
        var packets: [[UInt8]] = []
        packets.append(imageAnnouncePacket(jpegLength: jpegData.count, keyIndex: keyIndex))
        packets.append(contentsOf: imageDataChunks(jpegData: jpegData))
        return packets
    }
    
    /// Build all packets needed to set the boot logo.
    /// Sequence: LOG announce → STP flush → image chunks
    /// After sending, read device response and verify ACK_OK.
    /// - Parameter jpegData: The JPEG-encoded boot logo.
    /// - Returns: Array of packets to send sequentially.
    public static func setBootLogoPackets(jpegData: Data) -> [[UInt8]] {
        var packets: [[UInt8]] = []
        packets.append(logoAnnouncePacket(jpegLength: jpegData.count))
        packets.append(flushPacket())
        packets.append(contentsOf: imageDataChunks(jpegData: jpegData))
        return packets
    }
    
    // MARK: - Input Report Parsing
    
    /// Extracts the raw action code from an input report without interpreting it, or nil for
    /// an empty/no-op report. Used by the input diagnostic to verify the action-code-to-
    /// physical-control mapping against real hardware.
    public static func rawActionCode(_ data: [UInt8]) -> UInt8? {
        guard data.count >= 10, data[0] != 0 else { return nil }
        let code = data[inputActionCodeOffset]
        return code == InputActionCode.released ? nil : code
    }

    /// Parse a raw input report into a high-level DeviceEvent.
    ///
    /// Input reports are 512 bytes. `data[0] == 0` means empty/no-op.
    /// `data[9]` contains the V2 action code.
    ///
    /// IMPORTANT: this is a *stateless* decode of one report. The device reports a button's
    /// press and its release with the same action code, so this returns `.buttonDown` for
    /// both — pairing them into press/release is `InputEventPairer`'s job, and that is what
    /// the driver actually uses. Calling this directly will double-count every press.
    ///
    /// - Parameter data: Raw input report bytes.
    /// - Returns: A `DeviceEvent` if an action was detected, or `nil` for empty reports.
    public static func parseInputReport(_ data: [UInt8]) -> DeviceEvent? {
        guard let code = rawActionCode(data) else { return nil }
        return event(forActionCode: code)
    }

    /// Stateless mapping from an action code to the event it denotes. See
    /// `parseInputReport` for why button presses and releases both arrive here as
    /// `.buttonDown`.
    public static func event(forActionCode actionCode: UInt8) -> DeviceEvent? {
        switch actionCode {
        // Released / no action
        case InputActionCode.released:
            return nil
            
        // Display buttons 1–6
        case InputActionCode.displayButton1:
            return .buttonDown(.button0)
        case InputActionCode.displayButton2:
            return .buttonDown(.button1)
        case InputActionCode.displayButton3:
            return .buttonDown(.button2)
        case InputActionCode.displayButton4:
            return .buttonDown(.button3)
        case InputActionCode.displayButton5:
            return .buttonDown(.button4)
        case InputActionCode.displayButton6:
            return .buttonDown(.button5)
            
        // Side buttons
        case InputActionCode.sideButton7:
            return .buttonDown(.button6)
        case InputActionCode.sideButton8:
            return .buttonDown(.button7)
        case InputActionCode.sideButton9:
            return .buttonDown(.button8)
            
        // Encoder rotation
        case InputActionCode.encoder0CCW:
            return .encoderRotate(.encoder0, .counterClockwise)
        case InputActionCode.encoder0CW:
            return .encoderRotate(.encoder0, .clockwise)
        case InputActionCode.encoder1CCW:
            return .encoderRotate(.encoder1, .counterClockwise)
        case InputActionCode.encoder1CW:
            return .encoderRotate(.encoder1, .clockwise)
        case InputActionCode.encoder2CCW:
            return .encoderRotate(.encoder2, .counterClockwise)
        case InputActionCode.encoder2CW:
            return .encoderRotate(.encoder2, .clockwise)
            
        // Encoder presses
        case InputActionCode.encoder0Press:
            return .encoderPress(.encoder0)
        case InputActionCode.encoder1Press:
            return .encoderPress(.encoder1)
        case InputActionCode.encoder2Press:
            return .encoderPress(.encoder2)
            
        default:
            return nil
        }
    }
    
    // MARK: - Firmware Version
    
    /// Parse a firmware version string from a feature report response.
    /// Response is a null-terminated UTF-8 string, optionally preceded by report ID byte.
    public static func parseFirmwareVersion(from data: [UInt8]) -> String? {
        guard !data.isEmpty else { return nil }
        let startIndex = (data[0] == featureReportIDVersion) ? 1 : 0
        let stringBytes = data.dropFirst(startIndex).prefix(while: { $0 != 0 })
        return String(bytes: stringBytes, encoding: .utf8)
    }
    
    // MARK: - ACK Verification
    
    /// Check if a response from the device is an ACK OK.
    public static func isACKOK(_ data: [UInt8]) -> Bool {
        guard data.count >= responseACKOK.count else { return false }
        return Array(data.prefix(responseACKOK.count)) == responseACKOK
    }
}
