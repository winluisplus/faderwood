// Draws the app icon: a take being laid over an earlier one. Usage: swift scripts/make-icon.swift <folder.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1]); try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024, t = NSAffineTransform(); t.scale(by: s); t.concat()
    NSColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1).setFill(); NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
    let a: [CGFloat] = [90, 170, 260, 200, 330, 420, 300, 230, 340, 250, 150, 80], b: [CGFloat] = [60, 110, 90, 240, 180, 200, 460, 380, 200, 330, 230, 120]
    for (set, color, dx) in [(a, NSColor(red: 0.30, green: 0.56, blue: 0.95, alpha: 1), CGFloat(0)), (b, NSColor(red: 0.95, green: 0.36, blue: 0.31, alpha: 1), 26)] {
        color.setFill()
        for (i, h) in set.enumerated() { NSBezierPath(roundedRect: NSRect(x: 206 + CGFloat(i) * 52 + dx, y: 512 - h / 2, width: 20, height: h), xRadius: 10, yRadius: 10).fill() }
    }
    NSGraphicsContext.restoreGraphicsState(); return rep.representation(using: .png, properties: [:])!
}
for (n, k) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] { try! draw(n * k).write(to: out.appendingPathComponent("icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png")) }
