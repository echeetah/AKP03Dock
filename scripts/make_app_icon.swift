// Draws the app icon (design probe icon/v2, variant D2 "STEPS"): six keys filled with the
// icon dither at rising density — 1/8, 2/8, 3/8, 4/8, 6/8 — and the last one solid in the
// accent. It is the filter every icon on the deck passes through, drawn as a scale.
//
// Each pattern is an 8×8 Bayer threshold folded about the key's centre on an odd 13×13 grid,
// so every key is symmetric left/right and top/bottom.
//
// Regenerate with:  swift scripts/make_app_icon.swift Resources/AppIcon.icns
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: 1) }
let bg = c(14, 14, 14), line = c(44, 44, 44), ink = c(236, 236, 236), orange = c(255, 106, 26)

func bayer(_ n: Int) -> [Double] {
    var m = [0], s = 1
    while s < n {
        var next = [Int](repeating: 0, count: s * s * 4)
        for y in 0..<s { for x in 0..<s {
            let v = m[y * s + x] * 4
            next[y * 2 * s + x] = v; next[y * 2 * s + x + s] = v + 2
            next[(y + s) * 2 * s + x] = v + 3; next[(y + s) * 2 * s + x + s] = v + 1
        } }
        m = next; s *= 2
    }
    return m.map { (Double($0) + 0.5) / Double(n * n) }
}
let b8 = bayer(8)
let densities = [1 / 8.0, 2 / 8.0, 3 / 8.0, 4 / 8.0, 6 / 8.0, 1.0]
let grid = 13

func draw(_ s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = s / 1024

    // macOS icon grid: 824pt tile centred in 1024, continuous corners.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u),
                            xRadius: 185 * u, yRadius: 185 * u)
    bg.setFill(); tile.fill()
    line.setStroke(); tile.lineWidth = 3 * u; tile.stroke()

    let key: CGFloat = 196 * u, gap: CGFloat = 40 * u
    let x0 = 512 * u - (3 * key + 2 * gap) / 2, y0 = 512 * u - (2 * key + gap) / 2
    let pitch = key / CGFloat(grid), half = grid / 2
    for i in 0..<6 {
        let ox = x0 + CGFloat(i % 3) * (key + gap), oy = y0 + CGFloat(1 - i / 3) * (key + gap)
        (i == 5 ? orange : ink).setFill()
        for gy in 0..<grid { for gx in 0..<grid {
            let fx = abs(gx - half), fy = abs(gy - half)
            guard densities[i] > b8[(fy % 8) * 8 + fx % 8] else { continue }
            NSRect(x: ox + CGFloat(gx) * pitch + pitch * 0.1, y: oy + CGFloat(gy) * pitch + pitch * 0.1,
                   width: pitch * 0.8, height: pitch * 0.8).fill()
        } }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
    try! draw(CGFloat(base * scale)).representation(using: .png, properties: [:])!
        .write(to: set.appendingPathComponent(name))
} }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set.path, "-o", out]
try! task.run(); task.waitUntilExit()
print("wrote \(out)")
