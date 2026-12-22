// <module id="Core.DockController.Control" version="1.0.0" domain="DOM-ACTIONS" layer="LAY-ENGINE">
//   <purpose>The commands scripts send over the control socket: press a key, put text or an image on a key, clear it, switch page, read the status.</purpose>
//   <context>Keys are numbered as on the deck: 1–6 the screen keys, 7–9 the buttons below. Text and images set by a script are temporary — they cover the key until `clear` or until the app quits, and are never written into the profile.</context>
//   <map>
//     <symbol name="DockController.handleControlCommand">runs one command line and returns the reply</symbol>
//     <symbol name="DockController.controlHelp">the command list, as sent for `help`</symbol>
//   </map>
// </module>

import Foundation
import HID

extension DockController {
    public static let controlHelp = """
    ok commands: status | press <1-9> | set-text <1-6> <text> | set-image <1-6> <file> | clear <1-6|all> | page <n> | help
    """

    /// Main thread. Replies begin with "ok" or "error".
    public func handleControlCommand(_ line: String) -> String {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard let command = parts.first?.lowercased() else { return "error empty command" }
        func key(_ max: Int) -> Int? {
            guard parts.count > 1, let n = Int(parts[1]), (1...max).contains(n) else { return nil }
            return n - 1
        }
        Log.info("[Control] \(command)")
        switch command {
        case "help":
            return Self.controlHelp

        case "status":
            let page = activeProfile.map { "\($0.currentPageIndex + 1)/\($0.pages.count)" } ?? "-"
            return "ok connected=\(isConnected) sleeping=\(isSleeping) model=\(detectedModel.map { "\($0)" }?.replacingOccurrences(of: " ", with: "_") ?? "-") page=\(page) overrides=\(scriptOverrides.keys.sorted().map { "\($0 + 1)" }.joined(separator: ","))"

        case "press":
            guard let index = key(9) else { return "error usage: press <1-9>" }
            guard let page = activePage, let config = page.buttons[index] else { return "error key \(index + 1) has no action" }
            runPrimary(of: config, at: index, on: page)
            return "ok pressed \(index + 1)"

        case "set-text":
            guard let index = key(6), parts.count > 2 else { return "error usage: set-text <1-6> <text>" }
            setOverride(.generated(color: ColorRGB(r: 0, g: 0, b: 0), text: String(parts[2].prefix(40))), at: index)
            return "ok"

        case "set-image":
            guard let index = key(6), parts.count > 2 else { return "error usage: set-image <1-6> <file>" }
            let path = (parts[2] as NSString).expandingTildeInPath
            guard FileManager.default.isReadableFile(atPath: path) else { return "error cannot read \(parts[2])" }
            setOverride(path.lowercased().hasSuffix(".gif") ? .animatedGIF(path: path) : .file(path: path), at: index)
            return "ok"

        case "clear":
            if parts.count > 1, parts[1].lowercased() == "all" {
                let keys = Array(scriptOverrides.keys)
                scriptOverrides.removeAll()
                keys.forEach { renderButton(at: $0) }
                return "ok cleared \(keys.count)"
            }
            guard let index = key(6) else { return "error usage: clear <1-6|all>" }
            scriptOverrides[index] = nil
            renderButton(at: index)
            return "ok"

        case "page":
            guard parts.count > 1, let n = Int(parts[1]), let count = activeProfile?.pages.count, (1...count).contains(n)
            else { return "error usage: page <1-\(activeProfile?.pages.count ?? 1)>" }
            switchPage(to: n - 1)
            return "ok page \(n)"

        default:
            return "error unknown command \"\(command)\" — try help"
        }
    }

    private func setOverride(_ source: ImageSource, at index: Int) {
        scriptOverrides[index] = source
        renderButton(at: index)
        previewRevision &+= 1
    }
}
