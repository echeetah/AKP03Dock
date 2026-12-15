// <module id="Core.DeckFaceLayout" version="1.0.0" domain="DOM-RENDER" layer="LAY-MODEL">
//   <purpose>Physical geometry of the AKP03E face in millimetres, used to draw the configurator mockup.</purpose>
//   <context>Measured off an orthographic photo; must not change without re-measuring (testFaceLayoutIsPhysicallyCoherent).</context>
//   <map>
//     <symbol name="DeckFaceLayout">Physical layout of the AKP03E's face, in **millimetres**</symbol>
//     <symbol name="DeckFaceLayout.keyCenter">Centre of a display key, 0-5, laid out 3 across by 2 down</symbol>
//     <symbol name="DeckFaceLayout.sideButtonCenter">Centre of a side button, 0-2</symbol>
//     <symbol name="DeckFaceLayout.knobCenter">Centre of an encoder, 0-2. Encoder 0 is the large knob</symbol>
//     <symbol name="DeckFaceLayout.knobDiameter">public static func knobDiameter(_ index: Int) -&gt; CGFloat {</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import CoreGraphics

/// Physical layout of the AKP03E's face, in **millimetres**.
///
/// ## How these numbers were arrived at
///
/// Starting point was a straight-on product photograph: the face corners gave a device-space
/// coordinate system and each control's centre was projected into it, anchored to the
/// manufacturer's published body size of 130x80x60mm.
///
/// That measurement was then **corrected for parallax**. The knobs are tall cylinders shot at
/// an angle, so what a photo shows is the top disc, displaced from where the knob actually
/// meets the face — and displaced *further* for the taller large knob than for the small ones.
/// Measuring the discs put the large knob 4.4mm right of where it belongs, which read as the
/// right-hand cluster being subtly out of alignment. The same effect, smaller, pushed the
/// measured side-button positions left of the key columns they sit under.
///
/// ## Symmetry is structural here
///
/// Positions are therefore **derived from a few anchors** rather than listed as measurements,
/// so the relationships the hardware is designed around cannot drift apart when a number is
/// adjusted:
///
/// - side buttons are centred under the key columns;
/// - the large knob is centred horizontally between the two small knobs;
/// - the large knob is centred vertically between the two key rows;
/// - the small knobs share their row with the side buttons.
///
/// Millimetres keep the numbers checkable against the real object, and leave a single scale
/// factor as the only thing the view has to decide.
public enum DeckFaceLayout {

    // MARK: Face

    /// Overall face, from the published body dimensions.
    public static let faceWidth: CGFloat = 130
    public static let faceHeight: CGFloat = 80
    /// Corner radius of the body shell.
    public static let faceCornerRadius: CGFloat = 7

    // MARK: Key grid — the anchor everything else is positioned against

    /// The six LCD keys are square.
    public static let keySide: CGFloat = 18
    private static let keyFirstColumnX: CGFloat = 17.9
    private static let keyColumnPitch: CGFloat = 19.65
    private static let keyFirstRowY: CGFloat = 16.8
    private static let keyRowPitch: CGFloat = 21.2

    public static let keyColumnCentersX: [CGFloat] =
        (0..<3).map { keyFirstColumnX + keyColumnPitch * CGFloat($0) }
    public static let keyRowCentersY: [CGFloat] =
        (0..<2).map { keyFirstRowY + keyRowPitch * CGFloat($0) }

    /// Midline between the two key rows. The large knob is centred on it.
    public static let keyGridCenterY: CGFloat =
        (keyRowCentersY[0] + keyRowCentersY[1]) / 2

    /// Clearance between the top edge of the face and the top of the key grid. Doubles as the
    /// margin the bottom row is given, so the face is balanced top to bottom.
    public static let keyGridTopMargin: CGFloat = keyRowCentersY[0] - keySide / 2

    // MARK: Bottom row — side buttons and small knobs share it

    /// Shared centreline of the side buttons and the small knobs.
    ///
    /// Positioned so the row's **lowest** point clears the bottom edge by `keyGridTopMargin`,
    /// mirroring the key grid's clearance at the top. The lowest point is a small knob, not a
    /// side button: the knobs are the larger of the two (⌀18mm against ⌀13mm), so measuring
    /// from the buttons would leave the knobs hanging closer to the edge than intended.
    ///
    /// Sitting lower than this, the row read as crowding the bottom edge even while the raw
    /// clearance looked adequate — the knobs carry more visual weight than the numbers suggest.
    public static let bottomRowY: CGFloat =
        faceHeight - keyGridTopMargin - smallKnobDiameter / 2

    /// The three plain push-buttons, round and domed on the real unit. Smaller than the knobs,
    /// and centred under the key columns.
    public static let sideButtonDiameter: CGFloat = 13
    public static let sideButtonCentersX: [CGFloat] = keyColumnCentersX
    public static let sideButtonCenterY: CGFloat = bottomRowY

    // MARK: Knobs

    /// Right edge of the key grid — the knob cluster is positioned relative to it.
    public static let keyGridRightEdge: CGFloat = keyColumnCentersX[2] + keySide / 2

    /// Encoder 0: the large knob.
    public static let largeKnobDiameter: CGFloat = 34.3

    /// Encoders 1 and 2: the small pair, straddling the large knob's centreline.
    public static let smallKnobDiameter: CGFloat = 18
    private static let smallKnobPitch: CGFloat = 26.2

    /// Overall width of the three knobs taken together. The small pair is wider than the
    /// large knob (44.2mm against 34.3mm), so they, not it, define the cluster's edges.
    public static let knobClusterWidth: CGFloat = smallKnobPitch + smallKnobDiameter

    /// The cluster sits **equidistant** from the key grid and from the right edge of the face.
    ///
    /// Derived rather than measured. Placed by the photograph alone it crowded the keys —
    /// 3.5mm of clearance on the left against 16mm of empty body on the right — which read as
    /// the knobs being lumped in with the key grid instead of forming their own group. Centring
    /// it in that space gives 9.8mm on each side.
    ///
    /// Because the cluster is symmetric about the large knob, the cluster's centre and the
    /// large knob's centre are the same point.
    public static let largeKnobCenter = CGPoint(
        x: keyGridRightEdge + (faceWidth - keyGridRightEdge) / 2,
        y: keyGridCenterY
    )

    public static let smallKnobCenters: [CGPoint] = [
        CGPoint(x: largeKnobCenter.x - smallKnobPitch / 2, y: bottomRowY),
        CGPoint(x: largeKnobCenter.x + smallKnobPitch / 2, y: bottomRowY)
    ]

    // MARK: Lookups

    /// Centre of a display key, 0-5, laid out 3 across by 2 down.
    public static func keyCenter(_ index: Int) -> CGPoint {
        CGPoint(x: keyColumnCentersX[index % 3], y: keyRowCentersY[index / 3])
    }

    /// Centre of a side button, 0-2.
    public static func sideButtonCenter(_ index: Int) -> CGPoint {
        CGPoint(x: sideButtonCentersX[index], y: sideButtonCenterY)
    }

    /// Centre of an encoder, 0-2. Encoder 0 is the large knob.
    public static func knobCenter(_ index: Int) -> CGPoint {
        index == 0 ? largeKnobCenter : smallKnobCenters[index - 1]
    }

    public static func knobDiameter(_ index: Int) -> CGFloat {
        index == 0 ? largeKnobDiameter : smallKnobDiameter
    }
}
