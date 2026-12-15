// <module id="Core.KeyNames" version="1.0.0" domain="DOM-ACTIONS" layer="LAY-MODEL">
//   <purpose>Human names for macOS virtual key codes and hotkeys: "⌘⇧[" instead of "33 with command and shift".</purpose>
//   <context>Codes are the ANSI-layout virtual key codes (Carbon kVK_*), which is what HotkeyAction stores and what the recorder captures. Modifier order follows macOS menus: ⌃⌥⇧⌘. A code missing from the table is shown as "Key 0x..", never guessed.</context>
//   <depends>Foundation</depends>
//   <map>
//     <symbol name="KeyNames">namespace</symbol>
//     <symbol name="KeyNames.name">the label of one key code</symbol>
//     <symbol name="KeyNames.describe">a whole hotkey, modifiers first</symbol>
//   </map>
//   <changes>[v1.0.0 — hotkey recorder: created]</changes>
// </module>

import Foundation

public enum KeyNames {

    private static let table: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
        64: "F17", 65: "Num .", 67: "Num *", 69: "Num +", 71: "Clear", 75: "Num /", 76: "⌤", 78: "Num -",
        79: "F18", 80: "F19", 81: "Num =", 82: "Num 0", 83: "Num 1", 84: "Num 2", 85: "Num 3",
        86: "Num 4", 87: "Num 5", 88: "Num 6", 89: "Num 7", 90: "F20", 91: "Num 8", 92: "Num 9",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13",
        106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15", 114: "Help", 115: "↖",
        116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2", 121: "⇟", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// The label of one key code.
    public static func name(forKeyCode code: Int) -> String {
        table[code] ?? String(format: "Key 0x%02X", code)
    }

    /// A hotkey as macOS writes it in menus: ⌃⌥⇧⌘ then the key.
    public static func describe(_ hotkey: HotkeyAction) -> String {
        var s = ""
        if hotkey.control { s += "⌃" }
        if hotkey.option { s += "⌥" }
        if hotkey.shift { s += "⇧" }
        if hotkey.command { s += "⌘" }
        return s + name(forKeyCode: hotkey.keyCode)
    }
}
