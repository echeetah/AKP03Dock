// <module id="Core.SettingsStore" version="1.0.0" domain="DOM-PROFILES" layer="LAY-IO">
//   <purpose>App-wide settings in UserDefaults (brightness, theme, dither, idle sleep, OBS host/port) and the OBS password via the Keychain.</purpose>
//   <context>Reads are clamped and fall back to defaults for unknown values.</context>
//   <map>
//     <symbol name="SettingsStore">Simple persistence layer for user settings that should survive an app relaunch</symbol>
//   </map>
//   <invariant id="INV-SETTINGS-BRIGHTNESS-1" checks="REQ-SETTINGS-BRIGHTNESS" accepts="EXP-SETTINGS-BRIGHTNESS" proof="settings.brightness" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import HID

/// Simple persistence layer for user settings that should survive an app relaunch.
///
/// Non-sensitive values (brightness, OBS host/port) are stored in `UserDefaults`.
/// The OBS password is sensitive, so it is stored in the macOS Keychain instead via
/// `KeychainHelper`.
public final class SettingsStore {

    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let keychainService = "com.akp03dock.obs"
    private let keychainAccount = "obs-password"

    private enum Keys {
        static let brightness = "com.akp03dock.settings.brightness"
        static let deckThemeID = "com.akp03dock.settings.deckThemeID"
        static let ditherStyle = "com.akp03dock.settings.ditherStyle"
        static let idleSleepMinutes = "com.akp03dock.settings.idleSleepMinutes"
        static let allowUntestedDevices = "com.akp03dock.settings.allowUntestedDevices"
        static let obsHost = "com.akp03dock.settings.obsHost"
        static let obsPort = "com.akp03dock.settings.obsPort"
        static let obsConfigured = "com.akp03dock.settings.obsConfigured"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Brightness

    /// Display brightness, 0–100.
    ///
    /// Uses `object(forKey:)` rather than `double(forKey:)` to distinguish "never set" from a
    /// legitimately stored `0`: the old `stored == 0.0 ? 80 : stored` form made brightness 0
    /// impossible to persist, silently snapping the slider back to 80 on relaunch. The value
    /// is clamped on read because it is later converted with `UInt8(...)`, which traps — not
    /// throws — on an out-of-range Double.
    public var brightness: Double {
        get {
            guard let stored = defaults.object(forKey: Keys.brightness) as? Double else { return 80.0 }
            return max(0.0, min(100.0, stored))
        }
        set {
            let stored = max(0.0, min(100.0, newValue))
            defaults.set(stored, forKey: Keys.brightness)
            Evidence.emit("settings.brightness", module: "Core.SettingsStore", inv: "INV-SETTINGS-BRIGHTNESS-1",
                          req: "REQ-SETTINGS-BRIGHTNESS", exp: "EXP-SETTINGS-BRIGHTNESS",
                          verdict: brightness == stored ? .pass : .fail,
                          data: ["asked": "\(newValue)", "stored": "\(stored)"],
                          human: "brightness clamped to 0…100 and read back unchanged, 0 included")
        }
    }

    // MARK: - Appearance

    /// Identifier of the `DeckTheme` used to render key images. Falls back to the default for
    /// an unknown id, which happens if a theme is renamed or removed after being selected.
    public var deckThemeID: String {
        get { defaults.string(forKey: Keys.deckThemeID) ?? DeckTheme.industrialBraun.id }
        set { defaults.set(newValue, forKey: Keys.deckThemeID) }
    }

    /// How icons are dithered on the deck. Unknown or missing values fall back to the default.
    public var ditherStyle: DitherStyle {
        get { defaults.string(forKey: Keys.ditherStyle).flatMap(DitherStyle.init(rawValue:)) ?? .bayer8Accent }
        set { defaults.set(newValue.rawValue, forKey: Keys.ditherStyle) }
    }

    // MARK: - Idle Auto-Sleep

    /// Minutes of no deck activity before the display is put to sleep. `0` disables it.
    ///
    /// Distinct from system sleep: this is the deck going dark because the *deck* hasn't been
    /// touched, while the Mac itself may be in active use.
    public var idleSleepMinutes: Int {
        get { defaults.integer(forKey: Keys.idleSleepMinutes) }  // 0 (off) is the right default
        set { defaults.set(max(0, newValue), forKey: Keys.idleSleepMinutes) }
    }

    /// Also connect to N3-family decks nobody has checked on hardware (Mirabox N3, Soomfon,
    /// Redragon...). Off by default.
    public var allowUntestedDevices: Bool {
        get { defaults.bool(forKey: Keys.allowUntestedDevices) }
        set { defaults.set(newValue, forKey: Keys.allowUntestedDevices) }
    }

    // MARK: - OBS Connection

    public var obsHost: String {
        get { defaults.string(forKey: Keys.obsHost) ?? "localhost" }
        set { defaults.set(newValue, forKey: Keys.obsHost) }
    }

    public var obsPort: Int {
        get {
            let stored = defaults.integer(forKey: Keys.obsPort)
            return stored == 0 ? 4455 : stored
        }
        set { defaults.set(newValue, forKey: Keys.obsPort) }
    }

    /// Set once the user saves OBS connection settings. Gates auto-connect at launch so
    /// users who never use OBS don't get a perpetual background reconnect loop.
    public var obsConfigured: Bool {
        get { defaults.bool(forKey: Keys.obsConfigured) }
        set { defaults.set(newValue, forKey: Keys.obsConfigured) }
    }

    public var obsPassword: String {
        get { KeychainHelper.load(service: keychainService, account: keychainAccount) ?? "" }
        set {
            if newValue.isEmpty {
                KeychainHelper.delete(service: keychainService, account: keychainAccount)
            } else {
                KeychainHelper.save(newValue, service: keychainService, account: keychainAccount)
            }
        }
    }
}
