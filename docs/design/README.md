# Design record

The industrial redesign, as explored before it went into the app.

| File | What it is |
|---|---|
| `probe-01.html` | First probe: key-widget styles (K-1…K-4) and inspector styles (I-1…I-3). K-2 — the segmented level bar — and an I-1 + I-2 hybrid were chosen. |
| `probe-02.html` | Second probe. |
| `probe-03.html` | Interactive prototype of the whole window. Uses `akp03e_device.png`. |

## What changed on the way into the app

- **The device photograph was not carried over.** `probe-03` draws the mockup from a photo of the
  unit. In the app that put the photo's keys and knobs a little apart from the drawn ones, so every
  control appeared twice. The photo shows the real unit's positions, while `DeckFaceLayout` holds
  the *corrected* positions — knob cluster centred between the keys and the right edge, bottom row
  lifted to mirror the top margin — which were tuned deliberately. The mockup is drawn flat instead,
  from `DeckFaceLayout`.
- **Micrographics use real wire codes.** The probes print `REPORT 0x01` on every key, `0x51 / 0x52 /
  0x35` on every knob and `REPORT 0x02` for long press. The app shows each control's measured action
  code instead; `0x52` and `0x02` are not codes the device sends.
- **The key grid is 3×2**, three columns by two rows — `probe-03`'s header says 2×3.
