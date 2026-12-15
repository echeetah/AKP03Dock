// <module id="Core.KeyArrangement" version="1.0.0" domain="DOM-PROFILES" layer="LAY-MODEL">
//   <purpose>Rearranging keys: swapping two keys on a page or across pages, as drag and drop in the mockup does.</purpose>
//   <context>A swap moves the whole configuration (image, action, title, long press). Display keys (0–5) only trade with display keys and the round side buttons (6–8) only with side buttons: a side button has no screen, so an image moved there would silently disappear. Empty slots swap like any other.</context>
//   <depends>Foundation</depends>
//   <map>
//     <symbol name="KeyArrangement">namespace</symbol>
//     <symbol name="KeyArrangement.KeySlot">one key on one page</symbol>
//     <symbol name="KeyArrangement.canSwap">whether two slots may trade places</symbol>
//     <symbol name="KeyArrangement.swap">swap two slots in a page list; false when not allowed or out of range</symbol>
//   </map>
//   <changes>[v1.0.0 — drag and drop keys: created]</changes>
// </module>

import Foundation

public enum KeyArrangement {

    public struct KeySlot: Equatable, Sendable {
        public var page: Int
        public var key: Int
        public init(page: Int, key: Int) { self.page = page; self.key = key }
    }

    static let displayKeys = 0..<6
    static let sideButtons = 6..<9

    /// Display keys trade only with display keys, side buttons only with side buttons.
    public static func canSwap(_ a: KeySlot, _ b: KeySlot) -> Bool {
        guard a != b else { return false }
        return (displayKeys.contains(a.key) && displayKeys.contains(b.key))
            || (sideButtons.contains(a.key) && sideButtons.contains(b.key))
    }

    /// Swaps the two keys' whole configurations. Returns false, changing nothing, when the
    /// swap is not allowed or a page does not exist.
    @discardableResult
    public static func swap(_ a: KeySlot, _ b: KeySlot, in pages: inout [Page]) -> Bool {
        guard canSwap(a, b), pages.indices.contains(a.page), pages.indices.contains(b.page) else { return false }
        let first = pages[a.page].buttons[a.key]
        let second = pages[b.page].buttons[b.key]
        pages[a.page].buttons[a.key] = second
        pages[b.page].buttons[b.key] = first
        return true
    }
}
