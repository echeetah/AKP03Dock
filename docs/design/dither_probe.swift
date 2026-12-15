import AppKit

// Dither probe: same icons at the device's real 60×60, through several algorithms.
let dir = CommandLine.arguments[1]
let out = CommandLine.arguments[2]
let N = 60
typealias RGB = (Double, Double, Double)
let BG: RGB = (20/255, 20/255, 20/255), INK: RGB = (236/255, 236/255, 236/255), ACC: RGB = (1, 106/255, 26/255)

// --- load sources as 60×60 RGB on the key backdrop
func load(_ img: NSImage) -> [RGB] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: N, pixelsHigh: N, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor(deviceRed: BG.0, green: BG.1, blue: BG.2, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: N, height: N).fill()
    img.draw(in: NSRect(x: 0, y: 0, width: N, height: N))
    NSGraphicsContext.restoreGraphicsState()
    var px = [RGB]()
    for y in 0..<N { for x in 0..<N { let c = rep.colorAt(x: x, y: y)!
        px.append((Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))) } }
    return px
}
var sources: [(String, [RGB])] = []
for f in try! FileManager.default.contentsOfDirectory(atPath: dir).sorted() where f.hasSuffix(".png") {
    sources.append((String(f.dropLast(4)), load(NSImage(contentsOfFile: dir + "/" + f)!)))
}
let sym = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)!
    .withSymbolConfiguration(.init(pointSize: 27, weight: .semibold))!
let symImg = NSImage(size: NSSize(width: N, height: N), flipped: false) { _ in
    let tinted = sym.copy() as! NSImage; tinted.lockFocus(); NSColor.white.set()
    NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop); tinted.unlockFocus()
    tinted.draw(at: NSPoint(x: (60 - sym.size.width) / 2, y: (60 - sym.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
    return true }
sources.insert(("SF mic.fill", load(symImg)), at: 0)

// --- helpers
func lum(_ c: RGB) -> Double { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }
func sat(_ c: RGB) -> Double { let hi = max(c.0, c.1, c.2), lo = min(c.0, c.1, c.2); return hi > 0 ? (hi - lo) / hi : 0 }
/// Contrast stretch over non-backdrop pixels (p10..p97), as in the app.
func stretched(_ l: [Double]) -> [Double] {
    let content = l.filter { $0 > 0.12 }.sorted()
    var lo = 0.12, hi = 0.82
    if content.count > 30 { let a = content[content.count / 10], b = content[content.count * 97 / 100]; if b - a > 0.25 { lo = a; hi = b } }
    return l.map { max(0, min(1, ($0 - lo) / max(hi - lo, 0.01))) }
}
/// Light unsharp mask: restores edges the 60px downscale softened.
func sharpen(_ l: [Double], _ k: Double = 0.6) -> [Double] {
    var o = l
    for y in 0..<N { for x in 0..<N {
        var s = 0.0, n = 0.0
        for dy in -1...1 { for dx in -1...1 { let xx = x + dx, yy = y + dy
            if xx >= 0, yy >= 0, xx < N, yy < N { s += l[yy * N + xx]; n += 1 } } }
        o[y * N + x] = max(0, min(1, l[y * N + x] + k * (l[y * N + x] - s / n))) } }
    return o
}
func bayer(_ n: Int) -> [Double] {
    var m: [Int] = [0]; var size = 1
    while size < n { var nm = [Int](repeating: 0, count: size * size * 4)
        for y in 0..<size { for x in 0..<size { let v = m[y * size + x] * 4
            nm[y * 2 * size + x] = v; nm[y * 2 * size + x + size] = v + 2
            nm[(y + size) * 2 * size + x] = v + 3; nm[(y + size) * 2 * size + x + size] = v + 1 } }
        m = nm; size *= 2 }
    return m.map { (Double($0) + 0.5) / Double(n * n) }
}
func ordered(_ l: [Double], _ n: Int) -> [Bool] { let b = bayer(n); return (0..<N * N).map { l[$0] > b[($0 / N % n) * n + ($0 % N % n)] } }
/// Interleaved gradient noise — a cheap blue-noise-like threshold.
func ign(_ l: [Double]) -> [Bool] { (0..<N * N).map { i in let x = Double(i % N), y = Double(i / N)
    let t = (52.9829189 * ((0.06711056 * x + 0.00583715 * y).truncatingRemainder(dividingBy: 1))).truncatingRemainder(dividingBy: 1)
    return l[i] > t } }
typealias Kernel = (div: Double, taps: [(Int, Int, Double)])
let FS: Kernel = (16, [(1,0,7),(-1,1,3),(0,1,5),(1,1,1)])
let ATK: Kernel = (8, [(1,0,1),(2,0,1),(-1,1,1),(0,1,1),(1,1,1),(0,2,1)])
let JJN: Kernel = (48, [(1,0,7),(2,0,5),(-2,1,3),(-1,1,5),(0,1,7),(1,1,5),(2,1,3),(-2,2,1),(-1,2,3),(0,2,5),(1,2,3),(2,2,1)])
let SIERRA: Kernel = (32, [(1,0,5),(2,0,3),(-2,1,2),(-1,1,4),(0,1,5),(1,1,4),(2,1,2),(-1,2,2),(0,2,3),(1,2,2)])
/// Serpentine error diffusion to on/off.
func diffuse(_ l: [Double], _ k: Kernel) -> [Bool] {
    var e = l; var o = [Bool](repeating: false, count: N * N)
    for y in 0..<N { let rev = y % 2 == 1
        for i in 0..<N { let x = rev ? N - 1 - i : i; let v = e[y * N + x]; let on = v > 0.5; o[y * N + x] = on
            let err = v - (on ? 1 : 0)
            for (dx, dy, w) in k.taps { let xx = x + (rev ? -dx : dx), yy = y + dy
                if xx >= 0, xx < N, yy < N { e[yy * N + xx] += err * w / k.div } } } }
    return o
}
/// Three-colour error diffusion in RGB to {BG, INK, ACC}, after stretching each channel's
/// brightness range so a dim icon still reaches the palette.
func diffusePalette(_ px: [RGB], _ k: Kernel) -> [RGB] {
    let pal = [BG, INK, ACC]
    let ls = stretched(px.map(lum))
    // Rescale each pixel to its stretched luminance, keeping hue.
    var e: [RGB] = zip(px, ls).map { c, t in let l0 = max(lum(c), 0.001); let f = t / l0
        return (min(1.2, c.0 * f), min(1.2, c.1 * f), min(1.2, c.2 * f)) }
    var o = [RGB](repeating: BG, count: N * N)
    for y in 0..<N { let rev = y % 2 == 1
        for i in 0..<N { let x = rev ? N - 1 - i : i; let v = e[y * N + x]
            // Perceptual-ish weighted distance.
            let p = pal.min { a, b in
                func d(_ q: RGB) -> Double { let r = (v.0 + q.0) / 2
                    return (2 + r) * pow(v.0 - q.0, 2) + 4 * pow(v.1 - q.1, 2) + (3 - r) * pow(v.2 - q.2, 2) }
                return d(a) < d(b) }!
            o[y * N + x] = p
            let err = (v.0 - p.0, v.1 - p.1, v.2 - p.2)
            for (dx, dy, w) in k.taps { let xx = x + (rev ? -dx : dx), yy = y + dy
                if xx >= 0, xx < N, yy < N { let j = yy * N + xx; let f = w / k.div
                    e[j] = (e[j].0 + err.0 * f, e[j].1 + err.1 * f, e[j].2 + err.2 * f) } } } }
    return o
}
/// Luminance decides on/off (error diffused); colourfulness decides ink vs accent.
func lumThenAccent(_ px: [RGB], _ k: Kernel) -> [RGB] {
    let on = diffuse(sharpen(stretched(px.map(lum))), k)
    return (0..<N * N).map { on[$0] ? (sat(px[$0]) > 0.45 ? ACC : INK) : BG }
}
func mono(_ b: [Bool]) -> [RGB] { b.map { $0 ? INK : BG } }

// --- the variants
let variants: [(String, String, ([RGB]) -> [RGB])] = [
    ("SOURCE", "60×60, no dither", { $0 }),
    ("A · BAYER 4×4", "current (before accent)", { mono(ordered(stretched($0.map(lum)), 4)) }),
    ("B · BAYER 8×8", "finer ordered grid", { mono(ordered(stretched($0.map(lum)), 8)) }),
    ("C · BLUE NOISE", "IGN threshold", { mono(ign(stretched($0.map(lum)))) }),
    ("D · FLOYD–STEINBERG", "error diffusion", { mono(diffuse(stretched($0.map(lum)), FS)) }),
    ("E · ATKINSON", "classic Mac, crisp", { mono(diffuse(stretched($0.map(lum)), ATK)) }),
    ("F · JARVIS-JUDICE-NINKE", "smooth, wide kernel", { mono(diffuse(stretched($0.map(lum)), JJN)) }),
    ("G · ATKINSON + SHARPEN", "unsharp before dither", { mono(diffuse(sharpen(stretched($0.map(lum))), ATK)) }),
    ("H · BAYER 4 + ACCENT", "what ships now", { px in let l = stretched(px.map(lum)); let b = bayer(4)
        return (0..<N * N).map { l[$0] > b[($0 / N % 4) * 4 + ($0 % N % 4)] ? (sat(px[$0]) > 0.45 ? ACC : INK) : BG } }),
    ("I · ATKINSON + ACCENT", "sharpen, lum→on, colour→orange", { lumThenAccent($0, ATK) }),
    ("J · 3-COLOUR SIERRA", "true palette diffusion", { diffusePalette($0, SIERRA) }),
]

// --- sheet
let cell = 180, gap = 18, labelH = 54, left = 210
let W = left + variants.count * (cell + gap) + gap, H = labelH + sources.count * (cell + gap) + gap
let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
NSColor(deviceRed: 12/255, green: 12/255, blue: 12/255, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
func text(_ s: String, _ x: Int, _ y: Int, _ size: CGFloat, _ c: NSColor, bold: Bool = true) {
    NSAttributedString(string: s, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular),
        .foregroundColor: c, .kern: 0.8]).draw(at: NSPoint(x: x, y: H - y)) }
let dimC = NSColor(white: 0.54, alpha: 1), inkC = NSColor(white: 0.93, alpha: 1)
for (i, v) in variants.enumerated() { let x = left + gap + i * (cell + gap)
    text(v.0, x, 24, 11, i == 8 ? NSColor(deviceRed: 1, green: 0.42, blue: 0.1, alpha: 1) : inkC); text(v.1, x, 42, 10, dimC, bold: false) }
for (r, src) in sources.enumerated() {
    let y = labelH + r * (cell + gap)
    text(src.0.uppercased(), 16, y + cell / 2 + 6, 11, dimC)
    for (i, v) in variants.enumerated() {
        let px = v.2(src.1); let x0 = left + gap + i * (cell + gap)
        for py in 0..<N { for pxx in 0..<N { let c = px[py * N + pxx]
            NSColor(deviceRed: c.0, green: c.1, blue: c.2, alpha: 1).setFill()
            // rep row 0 is the top; sheet origin is bottom-left
            NSRect(x: x0 + pxx * 3, y: H - y - (py + 1) * 3, width: 3, height: 3).fill() } }
    }
}
NSGraphicsContext.restoreGraphicsState()
try! sheet.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)  \(W)×\(H)")
