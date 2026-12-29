// <module id="Core.DockController.Profiles" version="1.4.0" domain="DOM-PROFILES" layer="LAY-ENGINE">
//   <purpose>Profiles and pages from the controller side: auto-switching by frontmost app, pages and folders, key edits and moves, undo and versions, page-link remapping, import/export.</purpose>
//   <context>Every edit saves through ProfileManager (backups, undo stack) and repaints. Split out of DockController.swift (an extension; stored state stays in the class).</context>
//   <map>
//     <symbol name="DockController.copyButton">Copies a button's whole configuration — image, action, title, long press</symbol>
//     <symbol name="DockController.pasteButton">Pastes the copied configuration onto a button</symbol>
//     <symbol name="DockController.openFolder">Enters a folder page, remembering the page we came from</symbol>
//     <symbol name="DockController.closeFolder">Returns to whichever page opened the current folder</symbol>
//     <symbol name="DockController.switchProfile">- Parameter automatically: True when the switch was triggered by the frontmost app</symbol>
//     <symbol name="DockController.switchPage">public func switchPage(to index: Int) {</symbol>
//     <symbol name="DockController.setKeyImage">puts an image file (or GIF) on a display key, keeping its action</symbol>
//     <symbol name="DockController.updateButtonConfig">public func updateButtonConfig(at index: Int, config: ButtonConfig) {</symbol>
//     <symbol name="DockController.moveKey">swap a key of the current page with another key, here or on another page</symbol>
//     <symbol name="DockController.undo">revert the active profile's last edit (⌘Z)</symbol>
//     <symbol name="DockController.restoreVersion">restore the active profile from a backup; undoable</symbol>
//     <symbol name="DockController.versions">saved versions of the active profile, newest first</symbol>
//     <symbol name="DockController.updateEncoderConfig">public func updateEncoderConfig(at index: Int, config: EncoderConfig) {</symbol>
//     <symbol name="DockController.addPage">Appends a new empty page to the active profile and switches to it</symbol>
//     <symbol name="DockController.addFolderPage">Creates a page intended to be used as a folder and returns its index</symbol>
//     <symbol name="DockController.deletePage">Deletes a page from the active profile, keeping the current page index in range</symbol>
//     <symbol name="DockController.clearButton">Blanks a single key on the device using the protocol's own clear command</symbol>
//     <symbol name="DockController.shutdownDevice">Clears the panel and puts the device to sleep. Called when the app quits so the deck</symbol>
//     <symbol name="DockController.createProfile">public func createProfile(name: String, appBundleID: String? = nil) {</symbol>
//     <symbol name="DockController.exportActiveProfile">Writes the active profile to `url` as shareable JSON</symbol>
//     <symbol name="DockController.exportProfile">Writes the profile at `index` to `url` as shareable JSON</symbol>
//     <symbol name="DockController.setAutoSwitchApp">Ties the profile at `index` to an application, or unties it with nil</symbol>
//     <symbol name="DockController.risksOfProfile">Shell commands and Shortcuts in a profile file, read without importing</symbol>
//     <symbol name="DockController.importProfile">Imports a profile from `url` and switches to it</symbol>
//     <symbol name="DockController.deleteProfile">public func deleteProfile(at index: Int) {</symbol>
//     <symbol name="DockController.commitEdit">Publish a revision only after persistence succeeds.</symbol>
//   </map>
//   <invariant id="INV-PROF-AUTOSWITCH-1" checks="REQ-PROF-AUTOSWITCH" accepts="EXP-PROF-AUTOSWITCH" proof="profile.autoswitch" logs="evidence"/>
//   <invariant id="INV-PROF-PAGE-REFS-1" checks="REQ-PROF-PAGE-REFS" accepts="EXP-PROF-PAGE-REFS" proof="page.references-remapped" logs="evidence"/>
//   <invariant id="INV-P2-AK02" checks="REQ-P2-AK02" accepts="EXP-P2-AK02" proof="profile.persist-first" logs="evidence"/>
//   <invariant id="INV-R2-D03-35F7EA5" checks="REQ-R2-D03" accepts="EXP-R2-D03" proof="profile.edit-rolled-back" logs="evidence" />
//   <changes>[v1.4.0 — a page turn survives a failed save; page links in double tap, toggle and knob modes follow a page delete; the inspector reloads after undo, paste, drop, swap and page delete] [v1.3.0 — R2-D03] [v1.0.0 — split from DockController 2026-12-15] [v1.1.0 — AK01 preserve the selection if deletion fails] [v1.2.0 — AK02 persist before advancing selection or history]</changes>
// </module>

import Foundation
import AppKit
import HID
import Combine

extension DockController {

    // MARK: - Automatic Profile Switching


    /// Which profile should be active now that `bundleID` is frontmost, or nil to stay put.
    ///
    /// Pure and static so the rule can be tested without a device, a profile store, or a
    /// running app.
    ///
    /// Two cases, and the second is the one that is easy to forget: an app-specific profile has
    /// to be switched *away* from as well as to. The deck's keys send keystrokes to whatever
    /// application is frontmost, so leaving a DaVinci Resolve page up after switching to Finder
    /// means its next press sends ⌘B to Finder.
    static func profileSwitchTarget(forApp bundleID: String,
                                    profiles: [Profile],
                                    activeIndex: Int,
                                    baseProfileID: UUID?) -> Int? {
        let target = decideProfileSwitch(forApp: bundleID, profiles: profiles,
                                         activeIndex: activeIndex, baseProfileID: baseProfileID)
        // The keys type into the frontmost app, so after the decision the profile on screen must
        // be that app's own or one tied to no app — unless no such profile exists at all.
        let shown = target ?? activeIndex
        let owner = profiles.indices.contains(shown) ? profiles[shown].appBundleIdentifier : nil
        let ok = owner == nil || owner == bundleID || !profiles.contains { $0.appBundleIdentifier == nil }
        Evidence.emit("profile.autoswitch", module: "Core.DockController", inv: "INV-PROF-AUTOSWITCH-1",
                      req: "REQ-PROF-AUTOSWITCH", exp: "EXP-PROF-AUTOSWITCH", verdict: ok ? .pass : .fail,
                      data: ["app": bundleID, "shown": owner ?? "-", "switch": target.map(String.init) ?? "none"],
                      human: "profile on screen matches the frontmost app or belongs to none")
        return target
    }

    static func decideProfileSwitch(forApp bundleID: String,
                                            profiles: [Profile],
                                            activeIndex: Int,
                                            baseProfileID: UUID?) -> Int? {
        // 1. A profile claims this app.
        if let target = profiles.firstIndex(where: { $0.appBundleIdentifier == bundleID }) {
            return target == activeIndex ? nil : target
        }

        // 2. Nothing claims it, and what's on screen belongs to an app that isn't frontmost.
        guard profiles.indices.contains(activeIndex),
              profiles[activeIndex].appBundleIdentifier != nil else { return nil }

        // Return to the last deliberately chosen profile, as long as it isn't itself tied to an
        // app — one that is would only be switched away from again on the next app change.
        if let id = baseProfileID,
           let index = profiles.firstIndex(where: { $0.id == id }),
           profiles[index].appBundleIdentifier == nil {
            return index == activeIndex ? nil : index
        }

        // Otherwise the first unattached profile, which is the closest thing to a home page.
        guard let fallback = profiles.firstIndex(where: { $0.appBundleIdentifier == nil }),
              fallback != activeIndex else { return nil }
        return fallback
    }

    // MARK: - Copy & Paste

    /// Copies a button's whole configuration — image, action, title, long press.
    public func copyButton(at index: Int) {
        copiedButtonConfig = activePage?.buttons[index]
    }

    /// Pastes the copied configuration onto a button.
    @discardableResult
    public func pasteButton(to index: Int) -> Bool {
        guard let config = copiedButtonConfig, updateButtonConfig(at: index, config: config) else { return false }
        reloadInspector()
        return true
    }

    // MARK: - Folder Navigation



    /// Enters a folder page, remembering the page we came from.
    public func openFolder(pageIndex: Int) {
        guard let profile = activeProfile, profile.pages.indices.contains(pageIndex) else { return }
        // Re-entering the page you are already on would push a self-referential entry that
        // "back" could never meaningfully unwind.
        guard pageIndex != profile.currentPageIndex, switchPage(to: pageIndex) else { return }

        folderStack.append(profile.currentPageIndex)
        folderDepth = folderStack.count
    }

    /// Returns to whichever page opened the current folder.
    ///
    /// Falls back to page 0 when the stack is empty — that happens when a back button is
    /// placed on a page that wasn't entered as a folder, and going somewhere sensible beats
    /// doing nothing on a key the user clearly expects to navigate.
    public func closeFolder() {
        guard switchPage(to: folderStack.last ?? 0) else { return }
        _ = folderStack.popLast()
        folderDepth = folderStack.count
    }

    /// Clears folder navigation state. Called when the page context changes out from under
    /// the stack (profile switch, page deletion), where the remembered indices would either
    /// point at the wrong page or no longer exist.
    func resetFolderStack() {
        folderStack.removeAll()
        folderDepth = 0
    }

    // MARK: - Profile & Page Navigation

    /// - Parameter automatically: True when the switch was triggered by the frontmost app
    ///   changing rather than by the user. Only a deliberate choice updates the profile the
    ///   deck returns to when an app-specific profile stops applying.
    public func switchProfile(to index: Int, automatically: Bool = false) {
        guard index >= 0, index < profiles.count else { return }
        if !automatically { baseProfileID = profiles[index].id }
        resetFolderStack()
        profileManager.switchProfile(to: index)

        self.activeProfileIndex = index
        self.activeProfile = self.profileManager.activeProfile
        self.activePage = self.profileManager.activePage

        renderCurrentPage()
    }

    /// Which page is showing is navigation, not an edit: when the disk refuses the save (full,
    /// read-only), the error is reported and the deck still turns the page.
    @discardableResult
    public func switchPage(to index: Int) -> Bool {
        guard var profile = activeProfile, profile.pages.indices.contains(index) else { return false }
        profile.currentPageIndex = index
        if !commitEdit(profile) { publish(profile) }
        renderCurrentPage()
        return true
    }

    // MARK: - Configuration Updates

    /// Keep the controller, page preview and subsequent edits on the last persisted version.
    private func commitEdit(_ profile: Profile, context: String = "Failed to save profile",
                            resetInspectorOnFailure: Bool = false) -> Bool {
        do {
            try profileManager.saveProfile(profile)
        } catch {
            if resetInspectorOnFailure { reloadInspector() }
            reportError(error, context: context)
            return false
        }
        publish(profile)
        return true
    }

    private func publish(_ profile: Profile) {
        activeProfile = profile
        activePage = profile.pages[profile.currentPageIndex]
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        }
    }

    /// Rebuilds the open inspector after its key changed from outside it. The inspector keeps
    /// its own copy of the fields and saves all of them, so a stale one would write the old
    /// values back on the next edit.
    private func reloadInspector() { inspectorRevision &+= 1 }

    @discardableResult
    public func updateButtonConfig(at index: Int, config: ButtonConfig) -> Bool {
        guard var profile = activeProfile, var page = activePage else { return false }
        page.buttons[index] = config
        profile.pages[profile.currentPageIndex] = page
        guard commitEdit(profile, resetInspectorOnFailure: true) else { return false }
        renderButton(at: index)
        return true
    }

    /// Puts the image at `url` on display key `index`, keeping its action and title. A GIF
    /// becomes an animation. Returns false for a side button or a file that is not an image.
    @discardableResult
    public func setKeyImage(at index: Int, fileURL url: URL) -> Bool {
        guard index < 6, let page = activePage else { return false }
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "heic", "tiff", "bmp", "webp"].contains(ext) else { return false }
        var config = page.buttons[index] ?? ButtonConfig()
        config.imageSource = ext == "gif" ? .animatedGIF(path: url.path) : .file(path: url.path)
        guard updateButtonConfig(at: index, config: config) else { return false }
        reloadInspector()
        return true
    }

    /// Swaps a key of the current page with another key, on this page or another one (drag and
    /// drop in the mockup). Returns false when the swap is not allowed.
    @discardableResult
    public func moveKey(_ key: Int, to target: Int, onPage targetPage: Int? = nil) -> Bool {
        guard var profile = activeProfile else { return false }
        let from = KeyArrangement.KeySlot(page: profile.currentPageIndex, key: key)
        let to = KeyArrangement.KeySlot(page: targetPage ?? profile.currentPageIndex, key: target)
        guard KeyArrangement.swap(from, to, in: &profile.pages) else { return false }
        profile.modifiedAt = Date()
        guard commitEdit(profile, context: "Failed to move key") else { return false }
        reloadInspector()
        renderCurrentPage()
        return true
    }

    // MARK: - Undo and versions

    /// Reverts the active profile's last edit. The current page stays where it is.
    @discardableResult
    public func undo() -> Bool {
        guard let current = activeProfile, var previous = profileManager.undoStack.last(where: { $0.id == current.id }) else { return false }
        previous.currentPageIndex = min(current.currentPageIndex, previous.pages.count - 1)
        guard commitRestored(previous, recordUndo: false) else { return false }
        _ = profileManager.popUndo(for: current.id)
        refreshUndoCount()
        return true
    }

    /// Restores the active profile from one of its backups. The version being replaced is
    /// backed up and pushed onto the undo stack first, so a restore can itself be undone.
    public func restoreVersion(_ url: URL) {
        guard let current = activeProfile, var restored = try? profileManager.loadBackup(url),
              restored.id == current.id else {
            lastError = "That version could not be read."
            return
        }
        restored.currentPageIndex = min(current.currentPageIndex, restored.pages.count - 1)
        commitRestored(restored, recordUndo: true)
    }

    /// Saved versions of the active profile, newest first.
    public func versions() -> [(url: URL, date: Date?)] {
        guard let id = activeProfile?.id else { return [] }
        return profileManager.backups(for: id).map { ($0, ProfileManager.backupDate($0)) }
    }

    func refreshUndoCount() {
        undoCount = activeProfile.map { profileManager.undoCount(for: $0.id) } ?? 0
    }

    @discardableResult
    func commitRestored(_ profile: Profile, recordUndo: Bool) -> Bool {
        var p = profile
        p.modifiedAt = Date()
        do {
            try profileManager.saveProfile(p, recordUndo: recordUndo)
        } catch {
            reportError(error, context: "Failed to restore profile")
            return false
        }
        resetFolderStack()
        activeProfile = p
        activePage = p.pages[p.currentPageIndex]
        if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p }
        refreshUndoCount()
        reloadInspector()
        renderCurrentPage()
        return true
    }

    @discardableResult
    public func updateEncoderConfig(at index: Int, config: EncoderConfig) -> Bool {
        guard var profile = activeProfile, var page = activePage else { return false }
        page.encoders[index] = config
        profile.pages[profile.currentPageIndex] = page
        return commitEdit(profile, resetInspectorOnFailure: true)
    }

    /// Appends a new empty page to the active profile and switches to it.
    ///
    /// Until this existed, multi-page support was unreachable dead code: the model, the page
    /// switcher, `switchPage`, and `Action.switchPage` all worked, but nothing could ever
    /// create a second page, so every profile had exactly one.
    public func addPage() {
        guard var profile = activeProfile else { return }
        profile.pages.append(Page(name: "Page \(profile.pages.count + 1)"))
        profile.currentPageIndex = profile.pages.count - 1
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to add page")
            return
        }

        self.activeProfile = profile
        self.activePage = profile.pages[profile.currentPageIndex]
        if let index = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[index] = profile
        }

        renderCurrentPage()
    }

    /// Creates a page intended to be used as a folder and returns its index.
    ///
    /// Pre-populates key 0 with a "Back" button. That button is an ordinary button the user
    /// can move, restyle, or delete — the alternative, silently reserving a key that doesn't
    /// appear in the configurator, would make the deck and the editor disagree about what is
    /// on the page.
    ///
    /// Unlike `addPage()` this does NOT switch to the new page: the caller is in the middle of
    /// configuring a button on the current page and shouldn't be yanked away from it.
    @discardableResult
    public func addFolderPage(named name: String? = nil) -> Int? {
        guard var profile = activeProfile else { return nil }

        var page = Page(name: name ?? "Folder \(profile.pages.count + 1)")
        page.buttons[0] = ButtonConfig(
            imageSource: .sfSymbol(name: "chevron.backward"),
            action: .folderBack,
            title: "Back"
        )
        profile.pages.append(page)
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to create folder page")
            return nil
        }

        self.activeProfile = profile
        if let index = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[index] = profile
        }
        return profile.pages.count - 1
    }

    /// Deletes a page from the active profile, keeping the current page index in range.
    ///
    /// Refuses to delete the last page: a profile with no pages has no `activePage`, which
    /// would leave the device blank with no way back through the UI.
    public func deletePage(at index: Int) {
        guard var profile = activeProfile,
              profile.pages.count > 1,
              profile.pages.indices.contains(index) else { return }

        profile.pages.remove(at: index)
        // Page indices stored in actions shift. Without this, deleting page 2 of 3 left a
        // "go to page 3" key pointing past the end and a "go to page 2" key silently landing on
        // what used to be page 3.
        Self.remapPageReferences(in: &profile.pages, deleted: index)
        profile.currentPageIndex = min(profile.currentPageIndex, profile.pages.count - 1)
        profile.modifiedAt = Date()

        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to delete page")
            return
        }

        // Only the committed deletion invalidates the remembered page indices.
        resetFolderStack()
        reloadInspector() // the page number can stay the same while the page is another one
        self.activeProfile = profile
        self.activePage = profile.pages[profile.currentPageIndex]
        if let pIndex = self.profiles.firstIndex(where: { $0.id == profile.id }) {
            self.profiles[pIndex] = profile
        }

        renderCurrentPage()
    }

    // MARK: - Page references

    /// Shifts every page index stored in the pages' actions after `deleted` is removed: links
    /// past it move down one, links to it become no action. Returns how many were changed.
    @discardableResult
    static func remapPageReferences(in pages: inout [Page], deleted: Int) -> Int {
        var changed = 0
        func fix(_ action: Action) -> Action {
            switch action {
            case .switchPage(let i) where i == deleted: changed += 1; return .none
            case .switchPage(let i) where i > deleted: changed += 1; return .switchPage(pageIndex: i - 1)
            case .openFolder(let i) where i == deleted: changed += 1; return .none
            case .openFolder(let i) where i > deleted: changed += 1; return .openFolder(pageIndex: i - 1)
            case .multiAction(let actions, let delay): return .multiAction(actions: actions.map(fix), delayMs: delay)
            default: return action
            }
        }
        for p in pages.indices {
            for (key, var config) in pages[p].buttons {
                config.mapActions { action, _ in fix(action) }
                pages[p].buttons[key] = config
            }
            for (key, var enc) in pages[p].encoders {
                enc.mapActions { action, _ in fix(action) }
                pages[p].encoders[key] = enc
            }
        }
        let all = pages
        let dangling = all.flatMap { pageReferences(in: $0) }.filter { !all.indices.contains($0) }
        Evidence.emit("page.references-remapped", module: "Core.DockController", inv: "INV-PROF-PAGE-REFS-1",
                      req: "REQ-PROF-PAGE-REFS", exp: "EXP-PROF-PAGE-REFS", verdict: dangling.isEmpty ? .pass : .fail,
                      data: ["deleted": "\(deleted)", "remapped": "\(changed)", "dangling": "\(dangling.count)"],
                      human: "page links in actions follow the pages after a delete")
        return changed
    }

    /// Every page index a page's actions point at.
    static func pageReferences(in page: Page) -> [Int] {
        func refs(_ a: Action) -> [Int] {
            switch a {
            case .switchPage(let i), .openFolder(let i): return [i]
            case .multiAction(let actions, _): return actions.flatMap { refs($0) }
            default: return []
            }
        }
        var found: [Int] = []
        for var config in page.buttons.values { config.mapActions { action, _ in found += refs(action); return action } }
        for var enc in page.encoders.values { enc.mapActions { action, _ in found += refs(action); return action } }
        return found
    }

    /// Blanks a single key on the device using the protocol's own clear command.
    ///
    /// Distinct from rendering a black image: `CLE` tells the firmware to drop that key's
    /// image outright, rather than covering it with black pixels.
    public func clearButton(at index: Int) {
        let connected = isConnected
        renderQueue.async { [weak self] in
            guard let self = self, connected else { return }
            do {
                try self.driver.clearButton(UInt8(index))
                try self.driver.flush()
            } catch {
                self.reportError(error, context: "Failed to clear button \(index)")
            }
        }
    }

    /// Clears the panel and puts the device to sleep. Called when the app quits so the deck
    /// isn't left displaying a stale page by a process that no longer exists.
    public func shutdownDevice() {
        guard isConnected else { return }
        widgetEngine.stopAll()
        gifAnimator.stopAll()
        // Synchronous on purpose: the process is about to exit, so this must complete before
        // `applicationWillTerminate` returns rather than being queued and lost.
        do {
            try driver.shutdown()
        } catch {
            Log.error("[DockController] Shutdown command failed: \(error)")
        }
    }

    @discardableResult
    public func createProfile(name: String, appBundleID: String? = nil) -> Bool {
        var newProfile = Profile(name: name)
        newProfile.appBundleIdentifier = appBundleID
        do {
            try profileManager.saveProfile(newProfile)
        } catch {
            reportError(error, context: "Failed to create profile")
            return false
        }

        // saveProfile appends the committed profile, even if creation times are identical.
        profiles = profileManager.profiles
        guard let index = profiles.firstIndex(where: { $0.id == newProfile.id }) else { return false }
        switchProfile(to: index)
        return true
    }

    /// Writes the active profile to `url` as shareable JSON.
    public func exportActiveProfile(to url: URL) {
        guard let profile = activeProfile else { return }
        do {
            try profileManager.exportProfile(profile, to: url)
        } catch {
            reportError(error, context: "Failed to export profile")
        }
    }

    /// Writes the profile at `index` to `url` as shareable JSON.
    public func exportProfile(at index: Int, to url: URL) {
        guard profiles.indices.contains(index) else { return }
        do {
            try profileManager.exportProfile(profiles[index], to: url)
        } catch {
            reportError(error, context: "Failed to export profile")
        }
    }

    /// Ties the profile at `index` to an application, or unties it with nil.
    ///
    /// A profile tied to an app is switched to when that app comes to the front and away from
    /// when it leaves — see `profileSwitchTarget`.
    public func setAutoSwitchApp(_ bundleIdentifier: String?, forProfileAt index: Int) {
        guard profiles.indices.contains(index) else { return }
        var profile = profiles[index]
        let trimmed = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.appBundleIdentifier = (trimmed?.isEmpty ?? true) ? nil : trimmed
        profile.modifiedAt = Date()
        do {
            try profileManager.saveProfile(profile)
        } catch {
            reportError(error, context: "Failed to save profile")
            return
        }
        profiles[index] = profile
        if index == activeProfileIndex { activeProfile = profile }
    }

    /// The shell commands and Shortcuts in the profile at `url`, read without importing it.
    /// Throws if the file is not a profile.
    public func risksOfProfile(at url: URL) throws -> [ProfileRisk] {
        try profileManager.peekProfile(at: url).risks
    }

    /// Imports a profile from `url` and switches to it.
    public func importProfile(from url: URL) {
        do {
            try profileManager.importProfile(from: url)
            try profileManager.loadProfiles()
        } catch {
            reportError(error, context: "Failed to import profile")
            return
        }
        self.profiles = self.profileManager.profiles
        // Switch to the import so the user immediately sees what they just brought in.
        if let index = self.profiles.indices.last {
            self.switchProfile(to: index)
        }
    }

    public func deleteProfile(at index: Int) {
        do {
            try profileManager.deleteProfile(at: index)
        } catch {
            reportError(error, context: "Failed to delete profile")
            return
        }
        self.profiles = self.profileManager.profiles
        self.switchProfile(to: max(0, index - 1))
    }
}
