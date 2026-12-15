// <module id="App.MouseActionEditorView" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Shared editor for a mouse action: scroll or click.</purpose>
//   <map>
//     <symbol name="MouseActionEditorView">Editor for a `MouseAction` (scroll or click), shared by `ButtonInspectorView`,</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core

/// Editor for a `MouseAction` (scroll or click), shared by `ButtonInspectorView`,
/// `EncoderInspectorView`, and the multi-action step editor — the same reason
/// `HotkeyEditorView` exists, so the three call sites can't drift apart.
///
/// The state is bound as separate fields (see `MouseActionFields` in Core) rather than as one
/// `MouseAction`, matching how the hotkey editor and every other action editor here work, and
/// so that switching between Scroll and Click preserves what the user configured in the other
/// mode instead of resetting it.
struct MouseActionEditorView: View {
    /// Which variant of `MouseAction` is being edited. Defined on `MouseActionFields` in
    /// Core so the flat editor representation stays testable without linking SwiftUI.
    typealias Kind = MouseActionFields.Kind

    @Binding var kind: Kind
    @Binding var scrollDirection: ScrollDirection
    @Binding var scrollAmount: Int
    @Binding var clickButton: MouseButton
    @Binding var clickCount: Int
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SegmentGrid(Kind.allCases, selection: $kind, columns: 2) { $0.rawValue }
            .onChange(of: kind) { _ in onChange() }

            switch kind {
            case .scroll:
                FormLabel("Direction")
                SegmentGrid(ScrollDirection.allCases, selection: $scrollDirection, columns: 4) {
                    $0.displayName.replacingOccurrences(of: "Scroll ", with: "")
                }
                .onChange(of: scrollDirection) { _ in onChange() }

                FormField("Lines per Step") {
                    StepperKeys(value: $scrollAmount, in: 1...20)
                        .onChange(of: scrollAmount) { _ in onChange() }
                }

                Text("One line ≈ one notch of a physical wheel. On an encoder, this is how far each detent scrolls.")
                    .font(AppFonts.mono(9.5))
                    .foregroundColor(IndustrialUI.dim)
                    .fixedSize(horizontal: false, vertical: true)

            case .click:
                FormLabel("Button")
                SegmentGrid(MouseButton.allCases, selection: $clickButton, columns: 3) {
                    $0.displayName.replacingOccurrences(of: " Click", with: "")
                }
                .onChange(of: clickButton) { _ in onChange() }

                FormLabel("Clicks")
                SegmentGrid([1, 2, 3], selection: $clickCount, columns: 3) { ["Single", "Double", "Triple"][$0 - 1] }
                .onChange(of: clickCount) { _ in onChange() }

                Text("Clicks wherever the pointer already is — the cursor is never moved.")
                    .font(AppFonts.mono(9.5))
                    .foregroundColor(IndustrialUI.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
