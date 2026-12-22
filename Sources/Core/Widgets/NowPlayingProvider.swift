// <module id="Core.NowPlayingProvider" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-IO">
//   <purpose>Current track from Music or Spotify via AppleScript, cached off the render path.</purpose>
//   <context>Only asks players that are already running, so it never launches one.</context>
//   <map>
//     <symbol name="NowPlayingProvider">Reads the currently playing track from Music.app and Spotify</symbol>
//     <symbol name="NowPlayingProvider.Track">public struct Track: Equatable {</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import HID
import AppKit

/// Reads the currently playing track from Music.app and Spotify.
///
/// ## Why AppleScript, and not `MediaRemote`
///
/// The system-wide "now playing" state lives in the private `MediaRemote` framework. Using it
/// would cover every player at once, but it is undocumented and can break on any macOS update
/// — the same objection that got the temperature widget declined, so the same answer applies
/// here. AppleScript covers the two players that actually matter on a Mac, using a published
/// interface that Apple and Spotify both support.
///
/// ## Not launching things
///
/// Asking an app for its state through AppleScript **launches it if it isn't running**, which
/// would be an appalling thing for a status widget to do. So the player is first checked
/// against `NSWorkspace.runningApplications`, which needs no permission and starts nothing;
/// AppleScript only runs against a player that is already up.
///
/// ## Permissions
///
/// Scripting another app needs Automation permission (a separate prompt from Accessibility).
/// If it is denied, `snapshot` simply stays nil and the widget shows a dash — the widget must
/// degrade quietly, not nag.
///
/// ## Threading
///
/// `NSAppleScript` execution can take tens of milliseconds and must not run on the widget
/// render path. Refreshes happen on a private queue and publish into a lock-guarded snapshot
/// that renderers read cheaply.
public final class NowPlayingProvider {

    public struct Track: Equatable {
        public let title: String
        public let artist: String
        public let isPlaying: Bool
        /// Display name of the player it came from ("Music" / "Spotify").
        public let source: String
    }

    public static let shared = NowPlayingProvider()

    private let queue = DispatchQueue(label: "com.akp03dock.nowplaying", qos: .utility)
    private let lock = NSLock()
    private var cached: Track?
    private var lastRefresh: Date = .distantPast
    private var refreshInProgress = false

    /// Minimum spacing between AppleScript round-trips. The widget engine ticks once a second,
    /// but scripting two apps that often is needless load for information that changes on the
    /// scale of whole songs.
    private static let refreshInterval: TimeInterval = 3.0

    private struct Player {
        let bundleID: String
        let displayName: String
        /// AppleScript returning "state\ntitle\nartist", or an empty string when idle.
        let script: String
    }

    /// Spotify is checked first only because when both are running it is the more likely one
    /// to be the thing actually playing; if it is idle, Music still gets its turn.
    private static let players: [Player] = [
        Player(
            bundleID: "com.spotify.client",
            displayName: "Spotify",
            script: """
            tell application "Spotify"
                if player state is stopped then return ""
                return ((player state as text) & "\\n" & (name of current track) & "\\n" & (artist of current track))
            end tell
            """
        ),
        Player(
            bundleID: "com.apple.Music",
            displayName: "Music",
            script: """
            tell application "Music"
                if player state is stopped then return ""
                return ((player state as text) & "\\n" & (name of current track) & "\\n" & (artist of current track))
            end tell
            """
        )
    ]

    private init() {}

    /// The most recently read track, or nil if nothing is playing (or we can't tell).
    ///
    /// Cheap and non-blocking: returns the cached value and kicks off a background refresh if
    /// the cache is stale. Safe to call from a render path.
    public var snapshot: Track? {
        refreshIfNeeded()
        lock.lock(); defer { lock.unlock() }
        return cached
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
            let track = self.readCurrentTrack()
            self.lock.lock()
            self.cached = track
            self.lastRefresh = Date()
            self.refreshInProgress = false
            self.lock.unlock()
        }
    }

    /// Queries each running player in turn and returns the first that reports a track.
    /// Must not be called on the main thread.
    private func readCurrentTrack() -> Track? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))

        for player in Self.players {
            // The whole point: never script an app that isn't already running, or querying
            // "what's playing" would launch a music player.
            guard running.contains(player.bundleID) else { continue }
            guard let output = runAppleScript(player.script), !output.isEmpty else { continue }

            let lines = output.components(separatedBy: "\n")
            guard lines.count >= 3 else { continue }

            let title = lines[1].trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }

            return Track(
                title: title,
                artist: lines[2].trimmingCharacters(in: .whitespaces),
                isPlaying: lines[0].lowercased().contains("playing"),
                source: player.displayName
            )
        }
        return nil
    }

    private func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        if let error = error {
            // Expected and unremarkable when Automation permission hasn't been granted, or
            // when the player quits between the running-check and the query.
            Log.error("[NowPlaying] AppleScript failed: \(error[NSAppleScript.errorMessage] ?? error)")
            return nil
        }
        return result.stringValue
    }
}
