// <module id="Core.UpdateChecker" version="1.0.0" domain="DOM-LIFECYCLE" layer="LAY-IO">
//   <purpose>Opt-in, once a day: asks GitHub for the latest release and says when it is newer than this build.</purpose>
//   <context>Off unless the user switches it on in Setup. Sends one anonymous GET to api.github.com with a generic User-Agent; nothing about the user or the deck.</context>
//   <map>
//     <symbol name="UpdateChecker">the checker; `available` holds a newer version, if any</symbol>
//     <symbol name="UpdateChecker.isNewer">compares dotted versions, a leading "v" ignored</symbol>
//     <symbol name="UpdateChecker.checkIfDue">checks when enabled and a day has passed</symbol>
//   </map>
// </module>

import Foundation
import HID

public final class UpdateChecker: ObservableObject {
    public static let shared = UpdateChecker()
    public static let releasesURL = URL(string: "https://github.com/echeetah/AKP03Dock/releases/latest")!
    static let apiURL = URL(string: "https://api.github.com/repos/echeetah/AKP03Dock/releases/latest")!
    private static let enabledKey = "com.akp03dock.settings.checkForUpdates"
    private static let lastCheckKey = "com.akp03dock.settings.lastUpdateCheck"

    /// A newer version ("0.3.0"), or nil. Main thread.
    @Published public private(set) var available: String?

    public var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { checkIfDue(force: true) } else { available = nil }
        }
    }

    public static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// "v0.3.0" vs "0.2.1" → true. Missing parts count as 0; non-numbers end the comparison.
    public static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(tag), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    public func checkIfDue(force: Bool = false) {
        guard isEnabled else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard force || Date().timeIntervalSince1970 - last > 86_400 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)

        var request = URLRequest(url: Self.apiURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AKP03Dock-update-check", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                Log.info("[Update] check failed: \(error?.localizedDescription ?? "no release info")")
                return
            }
            let newer = Self.isNewer(tag, than: Self.currentVersion)
            Log.info("[Update] latest \(tag), this \(Self.currentVersion)\(newer ? " — update available" : "")")
            DispatchQueue.main.async {
                self?.available = newer ? tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")) : nil
            }
        }.resume()
    }
}
