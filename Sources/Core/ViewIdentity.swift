// <module id="Core.ViewIdentity" version="1.0.0" domain="DOM-UI" layer="LAY-MODEL">
//   <purpose>Identity values the configurator keys its views on: the fingerprint that decides when a key preview re-renders, and the identity that decides when the inspector reloads.</purpose>
//   <context>Moved out of the App target so tests can reach them; the App target has no tests. Both October bugs lived here: an unstable fingerprint re-rendered every key eight times a second (~92 % CPU), and an inspector identity without the page kept a placeholder star.fill that the next edit would have saved over KEY-01.</context>
//   <depends>Foundation</depends>
//   <map>
//     <symbol name="ViewIdentity">namespace</symbol>
//     <symbol name="ViewIdentity.fingerprint">stable string for a key's config: equal for equal configs, different when anything that renders changes</symbol>
//     <symbol name="ViewIdentity.inspector">identity of the inspector for one control on the active profile and page</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 follow-up 2026-12-15: moved from KeyPreviewImage and SettingsView]</changes>
// </module>

import Foundation

public enum ViewIdentity {

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        // Without sorted keys, dictionaries inside the config come out in a different order on
        // each call: the fingerprint "changed" on every body evaluation.
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    /// A cheap value that changes whenever the key's rendered appearance could change, and
    /// only then. Empty for an unset key.
    public static func fingerprint(of config: ButtonConfig?) -> String {
        guard let config = config, let data = try? encoder.encode(config) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The inspector for `control` must be rebuilt when the control, the profile or the page
    /// changes, and when the active page first appears (profiles load after the window opens).
    public static func inspector(control: String, profile: Profile?, pageLoaded: Bool) -> String {
        guard let profile = profile else { return "\(control)|none" }
        return "\(control)|\(profile.id)|\(profile.currentPageIndex)|\(pageLoaded)"
    }
}
