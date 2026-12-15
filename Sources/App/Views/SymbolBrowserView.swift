// <module id="App.SymbolBrowserView" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Searchable curated grid of SF Symbols.</purpose>
//   <map>
//     <symbol name="SymbolBrowserView">Searchable grid for picking an SF Symbol, instead of having to know its exact name</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI

/// Searchable grid for picking an SF Symbol, instead of having to know its exact name.
///
/// ## Why the list is hardcoded
///
/// There is no public API to enumerate SF Symbols. The real catalogue lives inside a private
/// system font and the SF Symbols app; the options are to bundle a name list, parse a private
/// resource, or make the user type names from memory. A curated list is the only one of those
/// that is both legal and stable across macOS versions.
///
/// It is therefore *not* exhaustive — it covers the symbols a deck key plausibly wants, in
/// categories. Anything missing can still be typed by hand into the field this sheet sits next
/// to, so the browser is a convenience, never the only way in.
///
/// Names are validated at render time: `NSImage(systemSymbolName:)` returning nil for a name
/// on a given macOS version simply hides it, so an entry that only exists on a newer system
/// degrades to being absent rather than to a broken tile.
struct SymbolBrowserView: View {
    /// Called with the chosen symbol name.
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    /// Symbols grouped by what someone would actually be looking for on a stream deck.
    private static let categories: [(name: String, symbols: [String])] = [
        ("Media", [
            "play.fill", "pause.fill", "stop.fill", "forward.fill", "backward.fill",
            "forward.end.fill", "backward.end.fill", "shuffle", "repeat", "music.note",
            "music.note.list", "hifispeaker.fill", "headphones", "waveform", "waveform.circle.fill"
        ]),
        ("Audio", [
            "speaker.fill", "speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.2.fill",
            "speaker.wave.3.fill", "speaker.zzz.fill", "mic.fill", "mic.slash.fill",
            "mic.circle.fill", "ear.fill"
        ]),
        ("Recording & Streaming", [
            "record.circle", "record.circle.fill", "video.fill", "video.slash.fill",
            "camera.fill", "camera.rotate.fill", "antenna.radiowaves.left.and.right",
            "dot.radiowaves.left.and.right", "livephoto", "rectangle.on.rectangle"
        ]),
        ("Communication", [
            "bubble.left.fill", "bubble.left.and.bubble.right.fill", "envelope.fill",
            "envelope.badge.fill", "phone.fill", "phone.down.fill", "bell.fill",
            "bell.slash.fill", "person.2.fill", "at"
        ]),
        ("System", [
            "gear", "gearshape.fill", "power", "lock.fill", "lock.open.fill", "moon.fill",
            "sun.max.fill", "display", "desktopcomputer", "laptopcomputer", "keyboard",
            "cursorarrow.click", "magnifyingglass", "trash.fill", "arrow.clockwise",
            "arrow.uturn.backward", "arrow.uturn.forward", "escape", "command", "option"
        ]),
        ("Files & Apps", [
            "folder.fill", "folder.badge.plus", "doc.fill", "doc.on.doc.fill", "square.and.arrow.down",
            "square.and.arrow.up", "terminal.fill", "safari.fill", "globe", "link",
            "app.fill", "square.grid.2x2.fill", "list.bullet", "calendar", "clock.fill"
        ]),
        ("Navigation", [
            "chevron.left", "chevron.right", "chevron.up", "chevron.down", "chevron.backward",
            "arrow.left", "arrow.right", "arrow.up", "arrow.down", "house.fill",
            "sidebar.left", "rectangle.grid.3x2.fill", "square.grid.3x3.fill"
        ]),
        ("Status & Symbols", [
            "star.fill", "heart.fill", "flag.fill", "bookmark.fill", "tag.fill",
            "checkmark.circle.fill", "xmark.circle.fill", "exclamationmark.triangle.fill",
            "questionmark.circle.fill", "info.circle.fill", "plus.circle.fill",
            "minus.circle.fill", "bolt.fill", "flame.fill", "sparkles", "wand.and.stars"
        ])
    ]

    /// Categories filtered by the search query, dropping any that end up empty, and dropping
    /// symbols this macOS version doesn't have.
    private var results: [(name: String, symbols: [String])] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return Self.categories.compactMap { category in
            let matches = category.symbols
                .filter { needle.isEmpty || $0.contains(needle) }
                .filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
            return matches.isEmpty ? nil : (category.name, matches)
        }
    }

    var body: some View {
        SheetChrome(micro: "SF Symbols · curated set", title: "Symbols") {
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
        } content: {
            VStack(spacing: 0) {
                TextField("Search symbols", text: $query)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if results.isEmpty {
                            FormNote("No matches. This list is a curated selection — any SF Symbol name can still be typed directly into the field.")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }

                        ForEach(results, id: \.name) { category in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    FormLabel(category.name)
                                    Spacer()
                                    MicroText(String(format: "%02d", category.symbols.count))
                                }

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                                    ForEach(category.symbols, id: \.self) { symbol in
                                        Button {
                                            onPick(symbol)
                                            dismiss()
                                        } label: {
                                            Image(systemName: symbol)
                                                .font(.system(size: 17))
                                                .foregroundColor(IndustrialUI.ink)
                                                .frame(width: 44, height: 44)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.panelHi))
                                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(IndustrialUI.line, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                        .help(symbol)
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(width: 440, height: 520)
    }
}
