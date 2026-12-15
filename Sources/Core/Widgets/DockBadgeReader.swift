// <module id="Core.DockBadgeReader" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-IO">
//   <purpose>Reads app notification badges from the Dock's accessibility tree.</purpose>
//   <context>No public API exists; AXStatusLabel is not contractual. If it disappears the badge simply does not draw.</context>
//   <map>
//     <symbol name="DockBadgeReader">Reads app notification badges — the red bubbles on Dock icons — so a deck key can show an</symbol>
//     <symbol name="DockBadgeReader.badgeCount">The numeric part of an app's badge, or nil if it has none</symbol>
//     <symbol name="DockBadgeReader.badge">Badge text for an app, or nil when it has none (or we couldn't read it)</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import AppKit
import ApplicationServices

/// Reads app notification badges — the red bubbles on Dock icons — so a deck key can show an
/// unread count.
///
/// ## The caveat, up front
///
/// **There is no public API for this.** macOS lets an app set its own badge and gives nobody a
/// way to read another app's. What this does instead is walk the Dock's own accessibility tree
/// and read each tile's `AXStatusLabel`, which is the badge text as VoiceOver would announce
/// it. That attribute is verified to exist on Dock tiles, but it is not contractual: Apple can
/// rename or remove it in any macOS release, and nothing will warn us.
///
/// This is the same class of fragility that got the temperature widget declined. It is built
/// anyway because, unlike that one, it degrades to *nothing* rather than to a plausible wrong
/// number: when the attribute goes away, `badge(forBundleIdentifier:)` returns nil and the
/// overlay simply doesn't draw. A silently-absent badge is acceptable; a silently-wrong
/// temperature was not.
///
/// ## Limitations worth knowing
///
/// - **Only apps in the Dock.** A badge on an app that isn't in the Dock has nowhere to be
///   read from. This is a Dock reader, not a notification reader.
/// - **The number is the app's, not ours.** Whatever the app puts on its Dock icon is what the
///   key shows. An app that badges unread *chats* while displaying unread *messages* in its own
///   window will legitimately disagree with itself — Telegram does exactly this, and which one
///   it publishes is a setting inside that app. There is no way to read the finer-grained count:
///   the Dock badge is the only number an app exposes to anyone else.
/// - **Only what the app chose to badge.** An app that shows unread state some other way
///   (a menu-bar glyph, an in-window count) reports nothing here.
/// - Badge text is whatever the app set: usually a number, sometimes "•", sometimes an
///   abbreviation like "99+". It is passed through as a string rather than parsed into an
///   integer, so nothing is lost or misread.
/// - Requires Accessibility permission, which the app already needs for hotkeys.
///
/// ## Threading
///
/// Walking the accessibility tree is a synchronous cross-process call and can take
/// milliseconds, so it must not run on the render path. Refreshes happen on a private queue
/// behind a throttled cache, the same shape as `NowPlayingProvider`.
public final class DockBadgeReader {

    public static let shared = DockBadgeReader()

    private let queue = DispatchQueue(label: "com.akp03dock.dockbadge", qos: .utility)
    private let lock = NSLock()
    /// Badge text keyed by bundle identifier. Absent means no badge.
    private var cached: [String: String] = [:]
    private var lastRefresh: Date = .distantPast
    private var refreshInProgress = false

    /// Badges change on the scale of arriving messages, and the walk is not free, so this is
    /// deliberately slower than the widget tick — but fast enough that a key can react to a new
    /// message while it still feels like a reaction.
    private static let refreshInterval: TimeInterval = 2.0

    private init() {}

    /// The numeric part of an app's badge, or nil if it has none.
    ///
    /// Badge text is whatever the app chose to set: usually a number, sometimes an
    /// abbreviation like "99+", sometimes a bare dot for "something, but not a count". Leading
    /// digits are taken where present; a non-numeric badge counts as `1`, so a dot still reads
    /// as "there is something here" rather than as nothing.
    public func badgeCount(forBundleIdentifier bundleID: String) -> Int? {
        guard let text = badge(forBundleIdentifier: bundleID) else { return nil }
        let digits = text.prefix { $0.isNumber }
        return digits.isEmpty ? 1 : Int(digits)
    }

    /// Badge text for an app, or nil when it has none (or we couldn't read it).
    ///
    /// Cheap and non-blocking: returns the cached value and kicks off a background refresh if
    /// the cache is stale. Safe to call from a render path.
    public func badge(forBundleIdentifier bundleID: String) -> String? {
        refreshIfNeeded()
        lock.lock(); defer { lock.unlock() }
        return cached[bundleID]
    }

    private func refreshIfNeeded() {
        lock.lock()
        let stale = Date().timeIntervalSince(lastRefresh) >= Self.refreshInterval
        let busy = refreshInProgress
        if stale && !busy { refreshInProgress = true }
        lock.unlock()

        guard stale, !busy else { return }

        queue.async { [weak self] in
            guard let self = self else { return }
            let badges = self.readBadges()
            self.lock.lock()
            self.cached = badges
            self.lastRefresh = Date()
            self.refreshInProgress = false
            self.lock.unlock()
        }
    }

    /// Walks the Dock's accessibility tree once and collects every tile that has a badge.
    ///
    /// Tiles are matched to apps by their `AXURL` (the app bundle's location) resolved to a
    /// bundle identifier, rather than by the tile's title: titles are display names, which are
    /// localised and can collide, while the URL is unambiguous.
    private func readBadges() -> [String: String] {
        guard AXIsProcessTrusted() else { return [:] }
        guard let dock = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }

        let dockElement = AXUIElementCreateApplication(dock.processIdentifier)
        var badges: [String: String] = [:]

        for list in Self.children(of: dockElement) {
            for tile in Self.children(of: list) {
                guard let badge = Self.string(tile, "AXStatusLabel"),
                      !badge.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                guard let bundleID = Self.bundleIdentifier(of: tile) else { continue }
                badges[bundleID] = badge
            }
        }
        return badges
    }

    // MARK: - Accessibility plumbing

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success
        else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    private static func bundleIdentifier(of tile: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(tile, "AXURL" as CFString, &value) == .success,
              let url = value as? URL else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}
