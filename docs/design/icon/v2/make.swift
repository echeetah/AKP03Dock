// Icon probe v2: four concepts, each about what the app does rather than what the device is.
// swift make.swift <outdir>
import AppKit

let out = CommandLine.arguments[1]
func c(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: a) }
let BG = c(14,14,14), PANEL = c(24,24,24), INK = c(236,236,236), DIM = c(70,70,70), LINE = c(44,44,44), ORANGE = c(255,106,26)

func bayer(_ n: Int) -> [Double] {
    var m = [0], s = 1
    while s < n { var nx = [Int](repeating: 0, count: s*s*4)
        for y in 0..<s { for x in 0..<s { let v = m[y*s+x]*4
            nx[y*2*s+x] = v; nx[y*2*s+x+s] = v+2; nx[(y+s)*2*s+x] = v+3; nx[(y+s)*2*s+x+s] = v+1 } }
        m = nx; s *= 2 }
    return m.map { (Double($0)+0.5)/Double(n*n) }
}
let B8 = bayer(8)

/// Dotted fill of a rect: square dots on a grid, lit where density beats the Bayer threshold.
func dither(_ r: NSRect, pitch: CGFloat, density: (CGFloat, CGFloat) -> Double, color: NSColor, dot: CGFloat = 0.78) {
    color.setFill()
    var gy = 0; var y = r.minY
    while y < r.maxY - 0.1 { var gx = 0; var x = r.minX
        while x < r.maxX - 0.1 {
            let u = (x - r.minX + pitch/2) / r.width, v = (y - r.minY + pitch/2) / r.height
            if density(u, v) > B8[(gy % 8) * 8 + gx % 8] {
                NSRect(x: x + pitch*(1-dot)/2, y: y + pitch*(1-dot)/2, width: pitch*dot, height: pitch*dot).fill() }
            x += pitch; gx += 1 }
        y += pitch; gy += 1 }
}

func tile(_ u: CGFloat, _ body: (CGFloat) -> Void) {
    let t = NSRect(x: 100*u, y: 100*u, width: 824*u, height: 824*u)
    let p = NSBezierPath(roundedRect: t, xRadius: 185*u, yRadius: 185*u)
    BG.setFill(); p.fill()
    NSGraphicsContext.current?.saveGraphicsState(); p.addClip()
    body(u)
    NSGraphicsContext.current?.restoreGraphicsState()
    LINE.setStroke(); p.lineWidth = 3*u; p.stroke()
}
func quietGrid(_ u: CGFloat) {
    DIM.withAlphaComponent(0.45).setFill()
    var y: CGFloat = 124*u; while y < 924*u { var x: CGFloat = 124*u
        while x < 924*u { NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 5*u, height: 5*u)).fill(); x += 40*u }
        y += 40*u }
}
func micro(_ s: String, _ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ color: NSColor = DIM, size: CGFloat = 34) {
    NSAttributedString(string: s, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size*u, weight: .bold),
        .foregroundColor: color, .kern: 8*u]).draw(at: NSPoint(x: x*u, y: y*u))
}
func doto(_ s: String, size: CGFloat, color: NSColor, center: NSPoint) {
    let f = NSFont(name: "Doto-Black", size: size) ?? NSFontManager.shared.font(withFamily: "Doto", traits: [], weight: 12, size: size)
        ?? .monospacedDigitSystemFont(ofSize: size, weight: .heavy)
    let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color])
    let sz = a.size(); a.draw(at: NSPoint(x: center.x - sz.width/2, y: center.y - sz.height/2))
}

// A · six keys as dot-matrix screens, one lit in the accent.
func A(_ u: CGFloat) { tile(u) { u in quietGrid(u)
    let k: CGFloat = 196*u, g: CGFloat = 40*u, x0 = 512*u - (3*k + 2*g)/2, y0 = 512*u - (2*k + g)/2 + 20*u
    for r in 0..<2 { for col in 0..<3 {
        let rect = NSRect(x: x0 + CGFloat(col)*(k+g), y: y0 + CGFloat(1-r)*(k+g), width: k, height: k)
        let p = NSBezierPath(roundedRect: rect, xRadius: 26*u, yRadius: 26*u)
        NSColor.black.setFill(); p.fill(); LINE.setStroke(); p.lineWidth = 3*u; p.stroke()
        let lit = r == 0 && col == 0
        dither(rect.insetBy(dx: 30*u, dy: 30*u), pitch: 17*u, density: { _, _ in lit ? 1 : 0.32 }, color: lit ? ORANGE : INK)
    } }
    micro("AKP03", 168, 176, u)
} }

// B · one key, close: the live readout the deck actually shows.
func B(_ u: CGFloat) { tile(u) { u in
    let key = NSRect(x: 212*u, y: 212*u, width: 600*u, height: 600*u)
    let p = NSBezierPath(roundedRect: key, xRadius: 70*u, yRadius: 70*u)
    NSColor.black.setFill(); p.fill(); LINE.setStroke(); p.lineWidth = 4*u; p.stroke()
    micro("CPU", 268, 700, u, c(138,138,138), size: 46)
    micro("LOAD", 640, 700, u, ORANGE, size: 40)
    doto("68%", size: 230*u, color: INK, center: NSPoint(x: 512*u, y: 500*u))
    let n = 12, w: CGFloat = 488*u, gap: CGFloat = 10*u, sw = (w - gap*CGFloat(n-1))/CGFloat(n)
    for i in 0..<n {
        (i < 8 ? (i >= 6 ? ORANGE : INK) : c(48,48,48)).setFill()
        NSRect(x: 268*u + CGFloat(i)*(sw+gap), y: 286*u, width: sw, height: 48*u).fill() }
} }

// C · the knob: flat, a dotted arc, one orange mark.
func C(_ u: CGFloat) { tile(u) { u in quietGrid(u)
    let ctr = NSPoint(x: 512*u, y: 500*u)
    for i in 0...30 {
        let a = (225.0 - Double(i)*270.0/30.0) * .pi/180, on = i <= 19
        let r: CGFloat = 300*u, d: CGFloat = (i % 5 == 0 ? 22 : 14)*u
        (on ? INK : DIM).setFill()
        NSBezierPath(ovalIn: NSRect(x: ctr.x + r*CGFloat(cos(a)) - d/2, y: ctr.y + r*CGFloat(sin(a)) - d/2, width: d, height: d)).fill() }
    let knob = NSBezierPath(ovalIn: NSRect(x: ctr.x - 220*u, y: ctr.y - 220*u, width: 440*u, height: 440*u))
    NSColor.black.setFill(); knob.fill(); LINE.setStroke(); knob.lineWidth = 5*u; knob.stroke()
    let a = (225.0 - 19.0*270.0/30.0) * .pi/180
    let t = NSAffineTransform(); t.translateX(by: ctr.x, yBy: ctr.y); t.rotate(byRadians: CGFloat(a) - .pi/2)
    let mark = NSBezierPath(roundedRect: NSRect(x: -18*u, y: 110*u, width: 36*u, height: 90*u), xRadius: 18*u, yRadius: 18*u)
    mark.transform(using: t as AffineTransform); ORANGE.setFill(); mark.fill()
    micro("ENC-01", 404, 150, u)
} }

// D · the dither itself: six keys filled at different dot densities, one in the accent.
func D(_ u: CGFloat) { tile(u) { u in
    let k: CGFloat = 196*u, g: CGFloat = 40*u, x0 = 512*u - (3*k + 2*g)/2, y0 = 512*u - (2*k + g)/2
    let dens: [Double] = [0.15, 0.35, 0.55, 0.75, 1.0, 0.9]
    for i in 0..<6 { let r = i / 3, col = i % 3
        let rect = NSRect(x: x0 + CGFloat(col)*(k+g), y: y0 + CGFloat(1-r)*(k+g), width: k, height: k)
        let lit = i == 5
        // Each key a radial falloff, like a dithered icon: dense core, thinning to the rim.
        dither(rect, pitch: 14*u, density: { x, y in
            let dx = Double(x - 0.5), dy = Double(y - 0.5)
            return lit ? 1.0 - (dx*dx + dy*dy) * 1.6 : dens[i] * (1.2 - (dx*dx + dy*dy) * 2.2) }, color: lit ? ORANGE : INK, dot: 0.82)
    }
} }

func render(_ f: (CGFloat) -> Void, _ s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    f(s / 1024); NSGraphicsContext.restoreGraphicsState(); return rep
}

// Registers Doto from the repo so variant B shows the real face.
let doto = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .appendingPathComponent("../../../../Resources/Fonts/Doto.ttf").standardized
CTFontManagerRegisterFontsForURL(doto as CFURL, .process, nil)

let variants: [(String, String, (CGFloat) -> Void)] = [("A", "GRID", A), ("B", "KEY", B), ("C", "KNOB", C), ("D", "DITHER", D)]
for (id, _, f) in variants {
    try! render(f, 1024).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(id).png")) }

// Compare sheet: each variant at 512 and at Dock-ish 128 / 64 / 32, on dark and light.
let W = 4 * 560 + 40, H = 860
let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
c(12,12,12).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
c(233,232,228).setFill(); NSRect(x: 0, y: 0, width: W, height: 150).fill()
for (i, v) in variants.enumerated() {
    let x0 = CGFloat(40 + i * 560)
    NSAttributedString(string: "\(v.0) · \(v.1)", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 22, weight: .bold),
        .foregroundColor: i == 0 ? INK : INK, .kern: 3]).draw(at: NSPoint(x: x0, y: CGFloat(H) - 50))
    let big = NSImage(size: NSSize(width: 1024, height: 1024)); big.addRepresentation(render(v.2, 1024))
    big.draw(in: NSRect(x: x0, y: 230, width: 512, height: 512))
    var x = x0
    for s in [128, 64, 32] as [CGFloat] {
        let img = NSImage(size: NSSize(width: s*2, height: s*2)); img.addRepresentation(render(v.2, s*2))
        img.draw(in: NSRect(x: x, y: 160 + (64 - min(s, 64)), width: s, height: s))
        img.draw(in: NSRect(x: x, y: 18 + (128 - s)/2, width: s, height: s))
        x += s + 30 }
}
NSGraphicsContext.restoreGraphicsState()
try! sheet.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/compare.png"))
print("ok")
