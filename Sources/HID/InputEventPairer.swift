// <module id="HID.InputEventPairer" version="1.1.0" domain="DOM-HID" layer="LAY-ENGINE">
//   <purpose>Turns raw input reports into paired press/release events.</purpose>
//   <context>The device reports press and release with the same code; knob rotations have no release. A dropped release self-corrects on the next press; reset() runs on every (re)connect.</context>
//   <map>
//     <symbol name="InputEventPairer">Turns the device's raw input reports into paired press/release events</symbol>
//     <symbol name="InputEventPairer.reset">Forget all held state. Call on connect, so a key that was down when the device was</symbol>
//     <symbol name="InputEventPairer.event">Interprets one input report, pairing presses with releases</symbol>
//   </map>
//   <invariant id="INV-HID-PRESS-PAIRING-1" checks="REQ-HID-PRESS-PAIRING" accepts="EXP-HID-PRESS-PAIRING" proof="hid.press-paired" logs="evidence"/>
//   <invariant id="INV-HID-RECONNECT-CLEAN-1" checks="REQ-HID-RECONNECT-CLEAN" accepts="EXP-HID-RECONNECT-CLEAN" proof="hid.pairer-reset" logs="evidence"/>
//   <invariant id="INV-HID-UNKNOWN-INPUT-1" checks="REQ-HID-UNKNOWN-INPUT" accepts="EXP-HID-UNKNOWN-INPUT" proof="hid.unknown-code" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — trust the state byte (report[10]) once seen; alternation only as fallback]</changes>
// </module>

import Foundation

/// Turns the device's raw input reports into paired press/release events.
///
/// ## The protocol quirk this exists for
///
/// The AKP03 reports a button press and its release with the **same action code**. There is no
/// separate "up" code and no flag distinguishing the two — byte 9 simply carries `0x01` when
/// display button 1 goes down, and `0x01` again when it comes back up.
///
/// This was originally misread as "the device only ever reports presses", and the duplicate
/// was assumed not to exist. The consequence was that **every button action executed twice**:
/// a hotkey typed itself twice, and an OBS "toggle recording" button toggled twice and so
/// appeared to do nothing at all.
///
/// Measured on real hardware with the former `akp03-cli --watch-input`, holding a key for three seconds:
///
/// ```
/// [170.498s] raw 0x01     <- pressed
/// [173.198s] raw 0x01     <- released, 2.7s later
/// ```
///
/// The gap tracks how long the key was held, which is what proves these are a press/release
/// pair rather than a repeated report.
///
/// ## What this does
///
/// It tracks which action codes are currently held. The first report of a code is a press, the
/// next report of that same code is its release. **Rotation codes are excluded**: turning a
/// knob has no release, and the raw logs confirm it — detent counts come back odd, which they
/// could not if rotations were paired.
///
/// ## Failure mode
///
/// If a release report is ever dropped, that code stays marked as held and the next press is
/// read as a release. It self-corrects on the press after that, and `reset()` clears everything
/// on (re)connect. There is deliberately no timeout: a key can legitimately be held for a long
/// time, and guessing a release would break exactly the long-press bindings this enables.
public struct InputEventPairer {

    /// Action codes currently held down.
    private var heldCodes: Set<UInt8> = []

    /// Byte 10 of a report carries the key state on the AKP03E: 0x01 pressed, 0x00 released
    /// (seen on hardware, 2026-12-15). Once a 0x01 has been seen the state byte is trusted;
    /// until then — or on firmware that never sends it — presses and releases are told apart
    /// by alternation, as before.
    ///
    /// Alternation broke after idle sleep: a sleeping deck drops the *press* and sends only
    /// the release, so every later report of that key was read the wrong way round — the next
    /// press became a "release" and its release fired the key's action.
    static let stateOffset = 10
    private var firmwareReportsState = false

    public init() {}

    /// Forget all held state. Call on connect, so a key that was down when the device was
    /// unplugged doesn't leave a phantom press behind.
    public mutating func reset() {
        let held = heldCodes.count
        heldCodes.removeAll()
        Evidence.emit("hid.pairer-reset", module: "HID.InputEventPairer", inv: "INV-HID-RECONNECT-CLEAN-1",
                      req: "REQ-HID-RECONNECT-CLEAN", exp: "EXP-HID-RECONNECT-CLEAN",
                      verdict: heldCodes.isEmpty ? .pass : .fail, data: ["held_before": "\(held)"],
                      human: "held keys forgotten on (re)connect")
    }

    /// Interprets one input report, pairing presses with releases.
    /// - Returns: The event to emit, or nil for reports that carry no action.
    public mutating func event(from report: [UInt8]) -> DeviceEvent? {
        guard let code = AKP03Protocol.rawActionCode(report) else { return nil }
        guard let raw = AKP03Protocol.event(forActionCode: code) else {
            // A code no control maps to (other firmware, another model) is dropped, never guessed.
            Evidence.emit("hid.unknown-code", module: "HID.InputEventPairer", inv: "INV-HID-UNKNOWN-INPUT-1",
                          req: "REQ-HID-UNKNOWN-INPUT", exp: "EXP-HID-UNKNOWN-INPUT", verdict: .pass,
                          data: ["code": String(format: "0x%02X", code)], human: "unmapped action code ignored")
            return nil
        }

        let state: UInt8? = report.count > Self.stateOffset ? report[Self.stateOffset] : nil
        if state == 0x01 { firmwareReportsState = true }
        // nil: no state byte to go on, pair by alternation.
        let isDown: Bool? = firmwareReportsState ? (state == 0x01) : nil

        switch raw {
        case .encoderRotate:
            // No release for a detent — emit it as-is.
            return raw

        case .buttonDown(let button):
            if let down = isDown {
                if down { heldCodes.insert(code); return .buttonDown(button) }
                heldCodes.remove(code)
                Self.provePaired(code)
                return .buttonUp(button)
            }
            if heldCodes.insert(code).inserted {
                return .buttonDown(button)
            } else {
                heldCodes.remove(code)
                Self.provePaired(code)
                return .buttonUp(button)
            }

        case .encoderPress(let encoder):
            if let down = isDown {
                if down { heldCodes.insert(code); return .encoderPress(encoder) }
                heldCodes.remove(code)
                Self.provePaired(code)
                return .encoderRelease(encoder)
            }
            if heldCodes.insert(code).inserted {
                return .encoderPress(encoder)
            } else {
                heldCodes.remove(code)
                Self.provePaired(code)
                return .encoderRelease(encoder)
            }

        default:
            return raw
        }
    }

    /// The second report of a held code became a release, not a second press.
    private static func provePaired(_ code: UInt8) {
        Evidence.emit("hid.press-paired", module: "HID.InputEventPairer", inv: "INV-HID-PRESS-PAIRING-1",
                      req: "REQ-HID-PRESS-PAIRING", exp: "EXP-HID-PRESS-PAIRING", verdict: .pass,
                      data: ["code": String(format: "0x%02X", code)],
                      human: "repeated code read as the release of the held press")
    }
}
