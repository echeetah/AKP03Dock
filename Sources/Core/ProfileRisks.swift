// <module id="Core.ProfileRisks" version="1.0.0" domain="DOM-PROFILES" layer="LAY-MODEL">
//   <purpose>Finds the keys in a profile that run code (shell commands, Shortcuts), so an import can warn first.</purpose>
//   <map>
//     <symbol name="ProfileRisk">One action in a profile that runs code: where it is and what it runs</symbol>
//     <symbol name="ProfileRisk.Kind">shell command or Shortcut</symbol>
//     <symbol name="Profile.risks">Every shell command and Shortcut in the profile, multi-actions included</symbol>
//   </map>
//   <invariants>
//     <inv id="INV-PROF-RISK-1">Every shellCommand and runShortcut reachable from a key, a long press, a knob or a multi-action is listed</inv>
//   </invariants>
// </module>

import Foundation

/// An action in a profile that runs code on a key press.
public struct ProfileRisk: Equatable, Sendable {
    public enum Kind: String, Sendable { case shellCommand = "Shell command", shortcut = "Shortcut" }
    public let kind: Kind
    /// "Page 1 · KEY-03 (long press)"
    public let location: String
    /// The command line or the shortcut's name.
    public let detail: String
}

extension Profile {
    /// Shell commands and Shortcuts anywhere in the profile. A shared profile with one of these
    /// can run anything as the user, so an import lists them and asks first.
    public var risks: [ProfileRisk] {
        var found: [ProfileRisk] = []
        func scan(_ action: Action?, _ where_: String) {
            switch action {
            case .shellCommand(let command)?: found.append(.init(kind: .shellCommand, location: where_, detail: command))
            case .runShortcut(let name)?: found.append(.init(kind: .shortcut, location: where_, detail: name))
            case .multiAction(let actions, _)?: actions.forEach { scan($0, where_ + " (multi)") }
            default: break
            }
        }
        for (p, page) in pages.enumerated() {
            for (b, config) in page.buttons.sorted(by: { $0.key < $1.key }) {
                let name = b < 6 ? String(format: "KEY-%02d", b + 1) : String(format: "SW-%02d", b - 5)
                scan(config.action, "Page \(p + 1) · \(name)")
                scan(config.longPressAction, "Page \(p + 1) · \(name) (long press)")
            }
            for (e, config) in page.encoders.sorted(by: { $0.key < $1.key }) {
                let name = String(format: "ENC-%02d", e + 1)
                scan(config.pressAction, "Page \(p + 1) · \(name) press")
                scan(config.clockwiseAction, "Page \(p + 1) · \(name) right")
                scan(config.counterClockwiseAction, "Page \(p + 1) · \(name) left")
            }
        }
        return found
    }
}
