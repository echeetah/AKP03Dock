// <module id="Core.ProfileManager" version="1.4.0" domain="DOM-PROFILES" layer="LAY-IO">
//   <purpose>Loads, saves, backs up, imports, exports and deletes profiles on disk.</purpose>
//   <context>One file per profile named by UUID. The folder is injectable so tests never touch the user's profiles. Backups keep the 10 newest versions per profile.</context>
//   <map>
//     <symbol name="ProfileManager">Manages loading, saving, and switching between profiles</symbol>
//     <symbol name="ProfileManager.loadProfiles">Load all profiles from disk</symbol>
//     <symbol name="ProfileManager.saveProfile">Save a profile to disk</symbol>
//     <symbol name="ProfileManager.backups">Snapshots of one profile, newest first. Each is a full profile JSON</symbol>
//     <symbol name="ProfileManager.exportProfile">Writes a profile to an arbitrary location as shareable JSON</symbol>
//     <symbol name="ProfileManager.peekProfile">Decodes a profile file without adding it</symbol>
//     <symbol name="ProfileManager.importProfile">Reads a profile from a file and adds it as a new profile</symbol>
//     <symbol name="ProfileManager.deleteProfile">Delete a profile</symbol>
//     <symbol name="ProfileManager.switchProfile">Switch to a profile by index</symbol>
//     <symbol name="ProfileManager.profileForApp">Find a profile matching a given app bundle identifier for auto-switching</symbol>
//     <symbol name="ProfileManager.undoCount">undo steps available for one profile</symbol>
//     <symbol name="ProfileManager.popUndo">take the newest undo step of one profile</symbol>
//     <symbol name="ProfileManager.loadBackup">read one backup file</symbol>
//     <symbol name="ProfileManager.backupDate">when a backup was taken, from its file name</symbol>
//   </map>
//   <invariant id="INV-PROF-CORRUPT-SKIP-1" checks="REQ-PROF-CORRUPT-SKIP" accepts="EXP-PROF-CORRUPT-SKIP" proof="profile.corrupt-skipped" logs="evidence"/>
//   <invariant id="INV-PROF-LOAD-VALID-1" checks="REQ-PROF-LOAD-VALID" accepts="EXP-PROF-LOAD-VALID" proof="profile.normalised" logs="evidence"/>
//   <invariant id="INV-PROF-BACKUP-1" checks="REQ-PROF-BACKUP" accepts="EXP-PROF-BACKUP" proof="profile.backup" logs="evidence"/>
//   <invariant id="INV-PROF-IMPORT-1" checks="REQ-PROF-IMPORT-IDENTITY" accepts="EXP-PROF-IMPORT-IDENTITY" proof="profile.import-identity" logs="evidence"/>
//   <invariant id="INV-P3-AK03" checks="REQ-P3-AK03" accepts="EXP-P3-AK03" proof="profile.save-throttled" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — undo stack, backups at most once a minute, version restore] [v1.2.0 — AK01 require a verified, exclusive backup before delete] [v1.3.0 — AK02 persist before advancing selection or history] [v1.4.0 — AK03 a rename does not encode both profiles to compare them; a recent verified backup skips the folder scan]</changes>
// </module>

import HID
import Foundation

/// Manages loading, saving, and switching between profiles.
public class ProfileManager {
    
    /// Directory where profiles are stored
    private let profilesDirectory: URL
    
    /// Currently loaded profiles
    public private(set) var profiles: [Profile] = []
    
    /// Index of the active profile
    public private(set) var activeProfileIndex: Int = 0
    
    /// The currently active profile
    public var activeProfile: Profile? {
        guard activeProfileIndex >= 0, activeProfileIndex < profiles.count else { return nil }
        return profiles[activeProfileIndex]
    }
    
    /// The currently active page
    public var activePage: Page? {
        guard let profile = activeProfile,
              profile.currentPageIndex >= 0,
              profile.currentPageIndex < profile.pages.count else { return nil }
        return profile.pages[profile.currentPageIndex]
    }
    
    /// Where superseded versions of a profile are kept. See `backUpExistingFile`.
    private let backupsDirectory: URL
    // Only a verified copy can skip the next directory scan. A delete always copies.
    private var lastSnapshot: (id: UUID, file: URL, date: Date)?

    /// How many superseded versions of each profile to keep. Saves happen on every edit, so
    /// this is a shallow undo history, not an archive — enough to recover from "I just wrecked
    /// this profile" without unbounded growth.
    private static let backupsPerProfile = 10

    /// Minimum time between two automatic backups of the same profile.
    static let backupInterval: TimeInterval = 60

    /// - Parameter directory: where profiles live. nil = the user's
    ///   `~/Library/Application Support/AKP03Dock/Profiles`. Tests pass a temporary folder: they
    ///   used to write corrupt and throwaway profiles straight into the user's real one.
    public init(directory: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.profilesDirectory = directory
            ?? appSupport.appendingPathComponent("AKP03Dock/Profiles", isDirectory: true)
        self.backupsDirectory = profilesDirectory.appendingPathComponent("Backups", isDirectory: true)

        // Create directories if needed
        try? FileManager.default.createDirectory(at: profilesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
    }
    
    // MARK: - CRUD
    
    /// Load all profiles from disk.
    public func loadProfiles() throws {
        // Non-recursive, so the Backups subdirectory is not loaded as live profiles.
        let files = try FileManager.default.contentsOfDirectory(at: profilesDirectory,
                                                                 includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        
        // Decode each file independently and skip the ones that fail. A single unreadable or
        // schema-incompatible file used to throw out of this whole function, which left
        // `profiles` empty, `activeProfile` nil, and the device permanently blank — one bad
        // file could brick every profile the user had.
        profiles = files.compactMap { url -> Profile? in
            do {
                return try decoder.decode(Profile.self, from: Data(contentsOf: url))
            } catch {
                Log.error("[ProfileManager] Skipping unreadable profile \(url.lastPathComponent): \(error)")
                Evidence.emit("profile.corrupt-skipped", module: "Core.ProfileManager", inv: "INV-PROF-CORRUPT-SKIP-1",
                              req: "REQ-PROF-CORRUPT-SKIP", exp: "EXP-PROF-CORRUPT-SKIP", verdict: .pass,
                              data: ["file": url.lastPathComponent],
                              human: "unreadable profile skipped; the others still load")
                return nil
            }
        }.map(Self.normalised).sorted { $0.createdAt < $1.createdAt }
        
        // Create a default profile if none exist
        if profiles.isEmpty {
            let defaultProfile = Profile(name: "Default")
            profiles.append(defaultProfile)
            try saveProfile(defaultProfile)
        }
    }
    
    /// A profile the rest of the app can rely on: at least one page, and a current page that
    /// exists. A hand-edited or older file could break either, and then `activePage` is nil and
    /// the deck stays blank with no error anywhere.
    static func normalised(_ profile: Profile) -> Profile {
        var p = profile
        var fixes: [String] = []
        if p.pages.isEmpty { p.pages = [Page()]; fixes.append("added a page") }
        if !p.pages.indices.contains(p.currentPageIndex) {
            fixes.append("current page \(p.currentPageIndex) -> 0")
            p.currentPageIndex = 0
        }
        Evidence.emit("profile.normalised", module: "Core.ProfileManager", inv: "INV-PROF-LOAD-VALID-1",
                      req: "REQ-PROF-LOAD-VALID", exp: "EXP-PROF-LOAD-VALID",
                      verdict: p.pages.indices.contains(p.currentPageIndex) ? .pass : .fail,
                      data: ["profile": p.name, "fixes": fixes.joined(separator: "; ")],
                      human: fixes.isEmpty ? "profile loaded as is" : "profile repaired on load")
        return p
    }

    /// Save a profile to disk.
    /// - Parameter recordUndo: push the version being replaced onto the undo stack. Off when
    ///   the save *is* an undo. Saves that only change the current page or the timestamp are
    ///   never recorded, so ⌘Z does not "undo" flipping pages.
    public func saveProfile(_ profile: Profile, recordUndo: Bool = true) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        
        let data = try encoder.encode(profile)
        let url = profilesDirectory.appendingPathComponent("\(profile.id.uuidString).json")
        try? backUpExistingFile(at: url, profileID: profile.id)
        try data.write(to: url, options: .atomic)
        if recordUndo, let old = profiles.first(where: { $0.id == profile.id }), !Self.sameContent(old, profile) {
            undoStack.append(old)
            if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
            onUndoChanged?()
        }

        // Keep the in-memory copy in sync with what was just persisted. Without this, any
        // later call that re-derives state from `profiles`/`activePage` (e.g. `switchProfile`,
        // even to the already-active index) would silently revert every edit made since this
        // manager was initialized back to whatever was loaded at startup.
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }
    
    // MARK: - Backups

    /// Copies the current on-disk version of a profile into `Backups/` before it is overwritten.
    ///
    /// Every edit in the configurator saves the whole profile, so a mis-edit (or a bug like the
    /// stale-closure one that once wrote edits onto the wrong button) silently replaces the only
    /// copy of the user's work. These snapshots make that recoverable.
    ///
    /// A normal save uses best-effort snapshots at the configured interval. A delete
    /// must make its own complete copy, including during a burst of edits.
    private func backUpExistingFile(at url: URL, profileID: UUID, force: Bool = false) throws {
        let fm = FileManager.default
        if !force {
            guard fm.fileExists(atPath: url.path) else { return }
            if let cached = lastSnapshot, cached.id == profileID,
               (0..<Self.backupInterval).contains(Date().timeIntervalSince(cached.date)),
               (try? fm.attributesOfItem(atPath: cached.file.path)[.type] as? FileAttributeType) == .typeRegular { return }
            if let newest = backups(for: profileID).first.flatMap(Self.backupDate),
               Date().timeIntervalSince(newest) < Self.backupInterval { return }
        }
        let stamp = ISO8601DateFormatter.backupStamp.string(from: Date())
        // A sortable suffix keeps forced versions in order inside the same second.
        let serial = String(format: "%020llu", DispatchTime.now().uptimeNanoseconds)
        let destination = backupsDirectory
            .appendingPathComponent("\(profileID.uuidString)-\(stamp)~\(serial)-\(UUID().uuidString).json")
        do {
            try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
            let attrs = try fm.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadUnknown) }
            try fm.copyItem(at: url, to: destination) // Fails on collision. No pre-delete.
            guard fm.contentsEqual(atPath: url.path, andPath: destination.path) else {
                throw CocoaError(.fileWriteUnknown)
            }
            lastSnapshot = (profileID, destination, Date())
            Evidence.emit("profile.backup", module: "Core.ProfileManager", inv: "INV-PROF-BACKUP-1",
                          req: "REQ-PROF-BACKUP", exp: "EXP-PROF-BACKUP", verdict: .pass,
                          data: ["backup": destination.lastPathComponent],
                          human: "verified snapshot before replacing or deleting the profile")
            // Never prune the snapshot we just verified, even after the clock went backwards.
            let older = backups(for: profileID).filter { $0.lastPathComponent != destination.lastPathComponent }
            for stale in older.dropFirst(Self.backupsPerProfile - 1) {
                try? fm.removeItem(at: stale)
            }
        } catch {
            Log.error("[ProfileManager] Could not back up \(url.lastPathComponent): \(error)")
            throw error
        }
    }

    /// Snapshots of one profile, newest first. Each is a full profile JSON.
    // MARK: - Undo and versions

    /// Previous versions of edited profiles, newest last, kept in memory for ⌘Z.
    public private(set) var undoStack: [Profile] = []
    private static let undoLimit = 50
    /// Called whenever the undo stack changes.
    public var onUndoChanged: (() -> Void)?

    /// How many steps can be undone for one profile.
    public func undoCount(for profileID: UUID) -> Int {
        undoStack.filter { $0.id == profileID }.count
    }

    /// Removes and returns the newest undo step of one profile.
    public func popUndo(for profileID: UUID) -> Profile? {
        guard let i = undoStack.lastIndex(where: { $0.id == profileID }) else { return nil }
        let p = undoStack.remove(at: i)
        onUndoChanged?()
        return p
    }

    /// Same keys, pages, name and app link — ignoring the current page and timestamps.
    static func sameContent(_ a: Profile, _ b: Profile) -> Bool {
        // Cheap structural changes prove inequality without encoding both profiles again.
        guard a.id == b.id, a.name == b.name, a.pages.count == b.pages.count,
              a.appBundleIdentifier == b.appBundleIdentifier else { return false }
        func key(_ p: Profile) -> Data? {
            let e = JSONEncoder(); e.outputFormatting = .sortedKeys
            var q = p; q.currentPageIndex = 0; q.modifiedAt = .distantPast
            return try? e.encode(q)
        }
        return key(a) == key(b)
    }

    /// Reads one backup file. Its id must be the profile's: restoring never changes identity.
    public func loadBackup(_ url: URL) throws -> Profile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return Self.normalised(try decoder.decode(Profile.self, from: Data(contentsOf: url)))
    }

    /// When a backup was taken, from its file name (`<id>-<stamp>[~<nonce>].json`).
    public static func backupDate(_ url: URL) -> Date? {
        let name = url.deletingPathExtension().lastPathComponent
        guard name.count > 37 else { return nil }
        return ISO8601DateFormatter.backupStamp.date(from: String(name.dropFirst(37).prefix { $0 != "~" }))
    }

    public func backups(for profileID: UUID) -> [URL] {
        guard let all = try? FileManager.default.contentsOfDirectory(
            at: backupsDirectory, includingPropertiesForKeys: nil) else { return [] }
        return all
            .filter { $0.lastPathComponent.hasPrefix(profileID.uuidString) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: - Import / Export

    /// Writes a profile to an arbitrary location as shareable JSON.
    public func exportProfile(_ profile: Profile, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profile).write(to: url, options: .atomic)
    }

    /// Reads a profile from a file without adding it, so the caller can look at it first
    /// (for example at `Profile.risks`).
    public func peekProfile(at url: URL) throws -> Profile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Profile.self, from: Data(contentsOf: url))
    }

    /// Reads a profile from a file and adds it as a new profile.
    ///
    /// The imported profile always gets a **fresh identity** — re-importing a profile exported
    /// from this same machine would otherwise share an `id` with the original and overwrite it,
    /// since profiles are stored in files named by UUID.
    /// - Returns: The imported profile, as stored.
    @discardableResult
    public func importProfile(from url: URL) throws -> Profile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Profile.self, from: Data(contentsOf: url))

        let imported = decoded.copyWithNewIdentity(name: uniqueName(basedOn: decoded.name))
        try saveProfile(imported)
        Evidence.emit("profile.import-identity", module: "Core.ProfileManager", inv: "INV-PROF-IMPORT-1",
                      req: "REQ-PROF-IMPORT-IDENTITY", exp: "EXP-PROF-IMPORT-IDENTITY",
                      verdict: imported.id != decoded.id ? .pass : .fail,
                      data: ["from": decoded.id.uuidString, "to": imported.id.uuidString, "name": imported.name],
                      human: "imported profile got a new identity and cannot overwrite the original")
        return imported
    }

    /// Returns a name not already in use, appending " 2", " 3", ... as needed — so importing
    /// the same profile twice gives two tellable-apart entries rather than two identical ones.
    private func uniqueName(basedOn name: String) -> String {
        let base = name.isEmpty ? "Imported Profile" : name
        guard profiles.contains(where: { $0.name == base }) else { return base }
        var suffix = 2
        while profiles.contains(where: { $0.name == "\(base) \(suffix)" }) { suffix += 1 }
        return "\(base) \(suffix)"
    }

    /// Delete a profile.
    public func deleteProfile(at index: Int) throws {
        guard index >= 0, index < profiles.count else { return }
        let profile = profiles[index]
        let url = profilesDirectory.appendingPathComponent("\(profile.id.uuidString).json")
        // Deleting is the one change that used to leave nothing behind: backups were only made
        // when a profile was overwritten. Keep a copy so a mistaken delete is recoverable.
        try backUpExistingFile(at: url, profileID: profile.id, force: true)
        try FileManager.default.removeItem(at: url)
        profiles.remove(at: index)
        
        if activeProfileIndex >= profiles.count {
            activeProfileIndex = max(0, profiles.count - 1)
        }
    }
    
    /// Switch to a profile by index.
    public func switchProfile(to index: Int) {
        guard index >= 0, index < profiles.count else { return }
        activeProfileIndex = index
    }
    
    /// Find a profile matching a given app bundle identifier for auto-switching.
    public func profileForApp(bundleIdentifier: String) -> Int? {
        profiles.firstIndex { $0.appBundleIdentifier == bundleIdentifier }
    }
}

private extension ISO8601DateFormatter {
    /// Filename-safe timestamp for backups: no colons (illegal on some filesystems and
    /// awkward everywhere), fixed width so lexicographic sorting is chronological sorting.
    static let backupStamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay,
                                   .withTime, .withTimeZone]
        return formatter
    }()
}
