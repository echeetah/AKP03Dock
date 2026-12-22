// <module id="Core.Diagnostics" version="1.0.0" domain="DOM-PROFILES" layer="LAY-MODEL">
//   <purpose>The text behind "Copy Diagnostics": versions, the deck, settings, raw input codes and the recent log, with nothing personal.</purpose>
//   <map>
//     <symbol name="DockController.diagnostics">builds the report</symbol>
//   </map>
//   <invariants>
//     <inv id="INV-DIAG-1">The report holds no profile contents, key labels, commands, paths or user names; the home folder is replaced by ~</inv>
//   </invariants>
// </module>

import Foundation
import HID

extension DockController {
    /// A report to paste into a GitHub issue. Main thread only (reads `@Published` state).
    public func diagnostics(now: Date = Date()) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info["CFBundleVersion"] as? String ?? "-"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var model = [CChar](repeating: 0, count: 64); var size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let settings = SettingsStore.shared

        var lines = [
            "AKP03 Dock \(version) (\(build))",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(String(cString: model))",
            "Report time \(ISO8601DateFormatter().string(from: now))",
            "",
            "Device: " + (isConnected ? (detectedModel.map {
                String(format: "%@ · VID %04X PID %04X", $0.description, $0.vendorID, $0.productID) } ?? "connected, unknown model")
                : "not connected"),
            "Firmware: \(firmwareVersion ?? "-")",
            "Sleeping: \(isSleeping)",
            "Accessibility granted: \(isAccessibilityGranted)",
            "",
            "Profiles: \(profiles.count) · active has \(activeProfile?.pages.count ?? 0) page(s)",
            "Brightness \(Int(brightness))% · idle sleep \(settings.idleSleepMinutes) min · dither \(settings.ditherStyle)",
            "Errors this session: \(Log.errorCount)",
            "Last error: \(lastError ?? "-")",
            "",
            "Input reports, as the deck sent them (last \(RawInputLog.capacity)):",
        ]
        lines += RawInputLog.shared.lines()
        lines += ["", "Recent log (\(Log.recent().count) lines):"]
        lines += Log.recent()
        // Log lines can carry file paths; keep the user name out of the report.
        let home = NSHomeDirectory()
        return lines.joined(separator: "\n").replacingOccurrences(of: home, with: "~")
    }
}
