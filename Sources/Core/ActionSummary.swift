// <module id="Core.ActionSummary" version="1.0.0" domain="DOM-ACTIONS" layer="LAY-MODEL">
//   <purpose>Short spoken descriptions of actions and keys, for VoiceOver labels on the deck picture.</purpose>
//   <map>
//     <symbol name="Action.summary">"Shortcut ⌘⇧4", "Open URL example.com", "Type text"...</symbol>
//     <symbol name="ButtonConfig.accessibilitySummary">the key's title and what it does, long press and double tap included</symbol>
//   </map>
// </module>

import Foundation

extension Action {
    /// A few words a screen reader can say for this action.
    public var summary: String {
        switch self {
        case .hotkey(let h): return "Shortcut \(KeyNames.describe(h))"
        case .mouse(let m):
            switch m {
            case .scroll(let d, _): return d.displayName
            case .click(let b, let n): return n > 1 ? "Double \(b.displayName)" : b.displayName
            }
        case .launchApp(let id): return "Open \(id.split(separator: ".").last.map(String.init) ?? id)"
        case .openURL(let url): return "Open \(URL(string: url)?.host ?? url)"
        case .mediaControl(let m): return "Media \(m.rawValue)"
        case .typeText: return "Type text"
        case .shellCommand: return "Run command"
        case .runShortcut(let name): return "Shortcut \(name)"
        case .obs: return "OBS"
        case .widget(let w): return w.rawValue
        case .switchProfile: return "Switch profile"
        case .switchPage(let i): return "Page \(i + 1)"
        case .multiAction(let actions, _): return "\(actions.count) actions"
        case .openFolder(let i): return "Open folder page \(i + 1)"
        case .folderBack: return "Back"
        case .microphoneMute: return "Mute microphone"
        case .none: return "No action"
        }
    }
}

extension ButtonConfig {
    /// "Record. Shortcut ⌘R; hold: Page 2; double tap: Type text".
    public var accessibilitySummary: String {
        var parts = [action.summary]
        if let a = longPressAction, !a.isNone { parts.append("hold: \(a.summary)") }
        if let a = doubleTapAction, !a.isNone { parts.append("double tap: \(a.summary)") }
        if let a = toggleAction, !a.isNone { parts.append("toggles with: \(a.summary)") }
        let what = parts.joined(separator: "; ")
        if let title = title, !title.isEmpty { return "\(title). \(what)" }
        return what
    }
}
