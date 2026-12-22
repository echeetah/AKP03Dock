// <module id="HID.DeviceTypes" version="1.1.0" domain="DOM-HID" layer="LAY-MODEL">
//   <purpose>Supported models, USB ids, button and encoder ids, and the wire codes each control sends.</purpose>
//   <context>Action codes are not in index order; the mapping is locked by testEncoderMappingMatchesHardware.</context>
//   <map>
//     <symbol name="USBVendorID">public enum USBVendorID {</symbol>
//     <symbol name="DeviceModel">Known AKP03 / Mirabox N3 family devices and their capabilities</symbol>
//     <symbol name="DeviceModel.matchable">the models to look for, with or without untested ones</symbol>
//     <symbol name="DeviceIdentifier">Identifies USB Vendor/Product ID pairs for devices</symbol>
//     <symbol name="DeviceIdentifier.isKnownDevice">Check if a given VID/PID matches a known AKP03 device</symbol>
//     <symbol name="InputActionCode">Raw USB HID event codes for the V2 API (AKP03 series)</symbol>
//     <symbol name="ButtonID">Identifies one of the 9 buttons on the AKP03 (6 display + 3 side)</symbol>
//     <symbol name="ButtonID.hexCode">Formats a wire code the way the configurator's micrographics print it</symbol>
//     <symbol name="EncoderID">Identifies one of the 3 rotary encoders (knobs) on the AKP03</symbol>
//     <symbol name="EncoderDirection">Direction of encoder rotation</symbol>
//     <symbol name="DeviceEvent">Events received from the AKP03 device</symbol>
//     <symbol name="DeviceConnectionState">Connection state of the AKP03 device</symbol>
//     <symbol name="AKP03Constants">Hardware constants for the AJAZZ AKP03 device</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — N3 family models behind allowUntested]</changes>
// </module>

import Foundation

// MARK: - USB Identifiers

public enum USBVendorID {
    public static let miraboxV1: UInt16 = 0x5548
    public static let miraboxV2: UInt16 = 0x0300
}

// MARK: - Device Models

/// Known devices of the AKP03 / Mirabox N3 family and their capabilities.
///
/// All of them send the same input codes; they differ in USB ids, key image size and rotation.
/// Only the AKP03E (`0300:3002`) has been checked on hardware here. The others come from the
/// opendeck-akp03 device table and are matched only when the user turns on untested devices.
public enum DeviceModel: Sendable, CaseIterable, CustomStringConvertible {
    case akp03
    case akp03e
    case akp03r
    case akp03rRev2
    case akp03eV1
    case miraboxN3_6602_1000
    case miraboxN3_6602_1002
    case miraboxN3_6603_1002
    case miraboxN3_6603_1003
    case soomfonSE
    case marsGamingMSDTwo
    case treasLinN3
    case redragonSS551

    public var description: String {
        switch self {
        case .akp03: return "AJAZZ AKP03"
        case .akp03e: return "AJAZZ AKP03E"
        case .akp03r: return "AJAZZ AKP03R"
        case .akp03rRev2: return "AJAZZ AKP03R (Rev 2)"
        case .akp03eV1: return "AJAZZ AKP03E (1002)"
        case .miraboxN3_6602_1000: return "Mirabox N3 (6602:1000)"
        case .miraboxN3_6602_1002: return "Mirabox N3 (6602:1002)"
        case .miraboxN3_6603_1002: return "Mirabox N3 (6603:1002)"
        case .miraboxN3_6603_1003: return "Mirabox N3 (6603:1003)"
        case .soomfonSE: return "Soomfon Stream Controller SE"
        case .marsGamingMSDTwo: return "Mars Gaming MSD-TWO"
        case .treasLinN3: return "TreasLin N3"
        case .redragonSS551: return "Redragon Skyrider SS-551"
        }
    }

    public var vendorID: UInt16 {
        switch self {
        case .akp03, .akp03e, .akp03r, .akp03rRev2, .akp03eV1: return USBVendorID.miraboxV2
        case .miraboxN3_6602_1000, .miraboxN3_6602_1002: return 0x6602
        case .miraboxN3_6603_1002, .miraboxN3_6603_1003: return 0x6603
        case .soomfonSE: return 0x1500
        case .marsGamingMSDTwo: return 0x0B00
        case .treasLinN3: return USBVendorID.miraboxV1
        case .redragonSS551: return 0x0200
        }
    }

    public var productID: UInt16 {
        switch self {
        case .akp03: return 0x1001
        case .akp03e: return 0x3002
        case .akp03r: return 0x1003
        case .akp03rRev2: return 0x3003
        case .akp03eV1: return 0x1002
        case .miraboxN3_6602_1000: return 0x1000
        case .miraboxN3_6602_1002, .miraboxN3_6603_1002: return 0x1002
        case .miraboxN3_6603_1003: return 0x1003
        case .soomfonSE: return 0x3001
        case .marsGamingMSDTwo, .treasLinN3: return 0x1001
        case .redragonSS551: return 0x2000
        }
    }

    /// Checked on real hardware. The rest are matched only with untested devices allowed.
    public var isTested: Bool { self == .akp03e }

    /// The models that were supported before untested devices could be switched on.
    public var isLegacySupported: Bool { [.akp03, .akp03e, .akp03r, .akp03rRev2].contains(self) }

    /// Newer firmware ("protocol 3" in opendeck-akp03): 64 px keys, rotated.
    var isProtocol3: Bool {
        [.akp03rRev2, .miraboxN3_6603_1002, .miraboxN3_6603_1003, .soomfonSE, .treasLinN3, .redragonSS551].contains(self)
    }

    public var buttonCount: Int { 9 }
    public var displayButtonCount: Int { 6 }
    public var sideButtonCount: Int { 3 }
    public var encoderCount: Int { 3 }

    public var packetSize: Int { 1024 }
    public var bootLogoResolution: (width: Int, height: Int) { (320, 240) }

    public var buttonImageResolution: Int {
        // The AKP03E (3002) is 60 px: measured on hardware (the former akp03-cli --diagnose-size), and the
        // value the independent ajazz-sdk uses, although opendeck-akp03 lists 64 for it.
        if self == .akp03e { return 60 }
        return isProtocol3 ? 64 : 60
    }

    public var requiresImageRotation: Bool {
        // Confirmed on the AKP03E: its screen buffer is portrait-native, so key images are
        // turned 90° clockwise. The rest follow opendeck-akp03 until someone checks.
        if self == .akp03e { return true }
        return isProtocol3
    }

    /// The models to match: the supported ones, plus the rest when untested devices are allowed.
    public static func matchable(allowUntested: Bool) -> [DeviceModel] {
        allCases.filter { allowUntested || $0.isLegacySupported }
    }
}

// MARK: - Device Identification

/// Identifies USB Vendor/Product ID pairs for devices.
public struct DeviceIdentifier: Sendable {
    public let vendorID: UInt16
    public let productID: UInt16
    
    public static let knownDevices: [DeviceIdentifier] = DeviceModel.matchable(allowUntested: false).map { 
        DeviceIdentifier(vendorID: $0.vendorID, productID: $0.productID) 
    }
    
    /// Check if a given VID/PID matches a known AKP03 device.
    public static func isKnownDevice(vendorID: UInt16, productID: UInt16) -> Bool {
        knownDevices.contains { $0.vendorID == vendorID && $0.productID == productID }
    }
}

// MARK: - Input Action Codes

/// Raw USB HID event codes for the V2 API (AKP03 series).
public enum InputActionCode {
    // Display Buttons (1-6)
    public static let displayButton1: UInt8 = 0x01
    public static let displayButton2: UInt8 = 0x02
    public static let displayButton3: UInt8 = 0x03
    public static let displayButton4: UInt8 = 0x04
    public static let displayButton5: UInt8 = 0x05
    public static let displayButton6: UInt8 = 0x06
    
    // Side Buttons (7-9)
    public static let sideButton7: UInt8 = 0x25
    public static let sideButton8: UInt8 = 0x30
    public static let sideButton9: UInt8 = 0x31
    
    // Encoders (Rotation)
    //
    // MEASURED ON REAL HARDWARE (the former akp03-cli --watch-input), do not "tidy" these into
    // numerical order. Encoder 0 and 1 used to be swapped here, so an action configured on
    // the large knob fired when the small left knob was turned.
    //
    //   index 0 = LARGE knob         CW 0x51  CCW 0x50  press 0x35
    //   index 1 = small LEFT knob    CW 0x91  CCW 0x90  press 0x33
    //   index 2 = small RIGHT knob   CW 0x61  CCW 0x60  press 0x34
    //
    // Indices are ordered to match the configurator's preview layout (large knob on top,
    // two small ones beneath it), so "Knob 1" in the UI is the knob the user points at.
    public static let encoder0CCW: UInt8 = 0x50
    public static let encoder0CW:  UInt8 = 0x51
    public static let encoder1CCW: UInt8 = 0x90
    public static let encoder1CW:  UInt8 = 0x91
    public static let encoder2CCW: UInt8 = 0x60
    public static let encoder2CW:  UInt8 = 0x61

    // Encoders (Press). Same measured mapping as above.
    public static let encoder0Press: UInt8 = 0x35
    public static let encoder1Press: UInt8 = 0x33
    public static let encoder2Press: UInt8 = 0x34
    
    // Common
    public static let released: UInt8 = 0x00
}

// MARK: - Button & Encoder Identification

/// Identifies one of the 9 buttons on the AKP03 (6 display + 3 side).
public enum ButtonID: UInt8, Sendable, CaseIterable, CustomStringConvertible {
    case button0 = 0  // Top-left display
    case button1 = 1  // Top-right display
    case button2 = 2  // Middle-left display
    case button3 = 3  // Middle-right display
    case button4 = 4  // Bottom-left display
    case button5 = 5  // Bottom-right display
    case button6 = 6  // Side button 7
    case button7 = 7  // Side button 8
    case button8 = 8  // Side button 9
    
    public var isDisplayButton: Bool {
        rawValue < 6
    }
    
    public var isSideButton: Bool {
        rawValue >= 6
    }
    
    /// Grid position as (column, row), zero-indexed. Nil for side buttons.
    /// The display grid is 3 columns wide by 2 rows tall (confirmed against real hardware).
    public var gridPosition: (column: Int, row: Int)? {
        switch self {
        case .button0: return (0, 0)
        case .button1: return (1, 0)
        case .button2: return (2, 0)
        case .button3: return (0, 1)
        case .button4: return (1, 1)
        case .button5: return (2, 1)
        default: return nil
        }
    }
    
    public var description: String {
        if let pos = gridPosition {
            return "Display Button \(rawValue) (\(pos.column),\(pos.row))"
        } else {
            return "Side Button \(rawValue + 1)"
        }
    }
    
    /// Total number of buttons on AKP03
    public static let count = 9
}

// MARK: - Wire codes per control

public extension ButtonID {
    /// The action code this control reports at byte 9 of an input report — the same code for
    /// press and release, which `InputEventPairer` tells apart.
    ///
    /// Read from `InputActionCode`, the values measured on hardware, so anything that displays
    /// a control's code (the configurator's micrographics, for one) shows the real one rather
    /// than a plausible-looking literal.
    var actionCode: UInt8 {
        switch self {
        case .button0: return InputActionCode.displayButton1
        case .button1: return InputActionCode.displayButton2
        case .button2: return InputActionCode.displayButton3
        case .button3: return InputActionCode.displayButton4
        case .button4: return InputActionCode.displayButton5
        case .button5: return InputActionCode.displayButton6
        case .button6: return InputActionCode.sideButton7
        case .button7: return InputActionCode.sideButton8
        case .button8: return InputActionCode.sideButton9
        }
    }

    /// The 1-based key id this display key is addressed by when an image is sent to it. Nil for
    /// the side buttons, which have no screen.
    var imageKeyID: UInt8? { isDisplayButton ? rawValue + 1 : nil }
}

public extension EncoderID {
    /// Action code reported per clockwise detent.
    var clockwiseCode: UInt8 {
        switch self {
        case .encoder0: return InputActionCode.encoder0CW
        case .encoder1: return InputActionCode.encoder1CW
        case .encoder2: return InputActionCode.encoder2CW
        }
    }

    /// Action code reported per counter-clockwise detent.
    var counterClockwiseCode: UInt8 {
        switch self {
        case .encoder0: return InputActionCode.encoder0CCW
        case .encoder1: return InputActionCode.encoder1CCW
        case .encoder2: return InputActionCode.encoder2CCW
        }
    }
}

/// Formats a wire code the way the configurator's micrographics print it.
public func hexCode(_ value: UInt8) -> String { String(format: "0x%02X", value) }

/// Identifies one of the 3 rotary encoders (knobs) on the AKP03.
///
/// Ordered to match the physical layout as drawn in the configurator: the large knob first,
/// then the two smaller knobs beneath it, left to right. The wire-level action codes are
/// *not* in that order — see `InputActionCode`.
public enum EncoderID: UInt8, Sendable, CaseIterable, CustomStringConvertible {
    case encoder0 = 0  // Large knob
    case encoder1 = 1  // Small knob, lower left
    case encoder2 = 2  // Small knob, lower right

    /// Human-readable physical description, used in the configurator so a knob's label
    /// unambiguously identifies which one the user should reach for.
    public var displayName: String {
        switch self {
        case .encoder0: return "Large Knob"
        case .encoder1: return "Small Knob (Left)"
        case .encoder2: return "Small Knob (Right)"
        }
    }
    
    /// HID report byte values for encoder press events
    public var pressCode: UInt8 {
        switch self {
        case .encoder0: return InputActionCode.encoder0Press // 0x35, large knob
        case .encoder1: return InputActionCode.encoder1Press // 0x33, small left
        case .encoder2: return InputActionCode.encoder2Press // 0x34, small right
        }
    }
    
    public var description: String { displayName }
    
    /// Total number of encoders on AKP03
    public static let count = 3
}

/// Direction of encoder rotation.
public enum EncoderDirection: Sendable {
    case clockwise
    case counterClockwise
}

// MARK: - Device Events

/// Events received from the AKP03 device.
public enum DeviceEvent: Sendable {
    /// A button was pressed down
    case buttonDown(ButtonID)
    /// A button was released
    case buttonUp(ButtonID)
    /// A button was long-pressed (v3 firmware only)
    case buttonLongPress(ButtonID)
    /// An encoder was rotated
    case encoderRotate(EncoderID, EncoderDirection)
    /// An encoder button was pressed
    case encoderPress(EncoderID)
    /// An encoder button was released
    case encoderRelease(EncoderID)
}

// MARK: - Device State

/// Connection state of the AKP03 device.
public enum DeviceConnectionState: Sendable {
    case disconnected
    case connecting
    case connected(firmwareVersion: String, serialNumber: String?)
    case error(String)
    
    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

// MARK: - AKP03 Device Constants

/// Hardware constants for the AJAZZ AKP03 device.
public enum AKP03Constants {
    /// Number of LCD buttons (3 columns x 2 rows — see `ButtonID.gridPosition`)
    public static let displayButtonCount = 6
    /// Number of side buttons
    public static let sideButtonCount = 3
    /// Total number of buttons
    public static let buttonCount = 9
    /// Number of rotary encoders
    public static let encoderCount = 3
    /// Button grid columns. 3 wide x 2 tall, confirmed against real hardware and against
    /// `ButtonID.gridPosition` — these two used to be transposed relative to each other.
    public static let gridColumns = 3
    /// Button grid rows
    public static let gridRows = 2
    /// Minimum brightness level
    public static let minBrightness: UInt8 = 0
    /// Maximum brightness level
    public static let maxBrightness: UInt8 = 100
}
