// <module id="Core.KeychainHelper" version="1.0.0" domain="DOM-OBS" layer="LAY-IO">
//   <purpose>Stores small secrets (the OBS password) in the macOS Keychain.</purpose>
//   <context>Secrets never go to UserDefaults or profile files.</context>
//   <map>
//     <symbol name="KeychainHelper">Minimal helper for storing small secrets (e.g. the OBS WebSocket password) in the</symbol>
//     <symbol name="KeychainHelper.save">Save (or update) a string value under the given service/account</symbol>
//     <symbol name="KeychainHelper.load">Load a previously-saved string value, or `nil` if none exists</symbol>
//     <symbol name="KeychainHelper.delete">Delete a stored value, if any</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import Security

/// Minimal helper for storing small secrets (e.g. the OBS WebSocket password) in the
/// macOS Keychain as a generic-password item scoped to this app.
public enum KeychainHelper {

    /// Save (or update) a string value under the given service/account.
    /// - Returns: `true` on success.
    @discardableResult
    public static func save(_ value: String, service: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        // If an item already exists, update it; otherwise add a new one.
        let existing = SecItemCopyMatching(query as CFDictionary, nil)
        if existing == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            return status == errSecSuccess
        } else {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(newItem as CFDictionary, nil)
            return status == errSecSuccess
        }
    }

    /// Load a previously-saved string value, or `nil` if none exists.
    public static func load(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Delete a stored value, if any.
    @discardableResult
    public static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
