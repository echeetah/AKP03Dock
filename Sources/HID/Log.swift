// <module id="HID.Log" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
//   <purpose>The app's log: unified logging (Console.app, subsystem com.akp03dock.app) plus the last lines in memory for "Copy Diagnostics".</purpose>
//   <map>
//     <symbol name="Log">namespace</symbol>
//     <symbol name="Log.info">an ordinary line</symbol>
//     <symbol name="Log.error">a failure; also kept in the error count</symbol>
//     <symbol name="Log.recent">the last lines, oldest first, with times</symbol>
//   </map>
//   <invariants>
//     <inv id="INV-LOG-1">At most `capacity` lines are kept; the oldest go first</inv>
//   </invariants>
// </module>

import Foundation
import os

/// Replaces bare `print`: lines go to the unified log, where Console.app can show them, and the
/// last few hundred stay in memory so a user can paste them into a bug report.
public enum Log {
    public static let capacity = 400
    private static let logger = Logger(subsystem: "com.akp03dock.app", category: "app")
    private static let lock = NSLock()
    private static var lines: [String] = []
    private static var errors = 0
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        keep("    " + message)
    }

    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        lock.lock(); errors += 1; lock.unlock()
        keep("ERR " + message)
    }

    /// The kept lines, oldest first.
    public static func recent() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }

    /// Errors logged since launch.
    public static var errorCount: Int {
        lock.lock(); defer { lock.unlock() }
        return errors
    }

    private static func keep(_ line: String) {
        let text = stamp.string(from: Date()) + " " + line
        lock.lock()
        lines.append(text)
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
        lock.unlock()
        #if DEBUG
        print(text)
        #endif
    }
}
