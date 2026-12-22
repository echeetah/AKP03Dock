// <module id="HID.RawInputLog" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
//   <purpose>The last input reports as the deck sent them, for "Copy Diagnostics": how an untested model's key and knob codes are checked.</purpose>
//   <context>Each line shows the bytes before interpretation next to what the app made of them. Reports with no action code are acknowledgements on known firmware; they are only counted, with the last one kept, in case an unknown firmware puts its code elsewhere.</context>
//   <map>
//     <symbol name="RawInputLog">a thread-safe ring of recent input reports</symbol>
//     <symbol name="RawInputLog.record">adds one report and its interpretation</symbol>
//     <symbol name="RawInputLog.lines">the report section, oldest first</symbol>
//   </map>
//   <changes>[v1.0.0 — replaces akp03-cli --watch-input]</changes>
// </module>

import Foundation

public final class RawInputLog: @unchecked Sendable {
    public static let shared = RawInputLog()
    public static let capacity = 40

    private let lock = NSLock()
    private var entries: [String] = []
    private var withoutCode = 0
    private var lastWithoutCode = ""
    private let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public init() {}

    /// - Parameter event: what the app decoded, or nil when it did not recognise the report.
    public func record(_ data: [UInt8], event: DeviceEvent?, at date: Date = Date()) {
        let head = data.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " ")
        lock.lock(); defer { lock.unlock() }
        guard let code = AKP03Protocol.rawActionCode(data) else {
            withoutCode += 1
            lastWithoutCode = head
            return
        }
        let meaning = event.map { "\($0)" } ?? "not recognised"
        entries.append("\(stamp.string(from: date)) code \(String(format: "0x%02X", code)) [\(head)] \(meaning)")
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    public func lines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return entries + ["Reports without a code: \(withoutCode)" + (withoutCode > 0 ? ", last [\(lastWithoutCode)]" : "")]
    }
}
