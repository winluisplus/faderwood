// Draws docs/banner.png: a mixing desk whose fader caps are cut from wood. Usage: swift scripts/make-banner.swift <out.png>
import AppKit
let W: CGFloat = 1600, H: CGFloat = 520, k: CGFloat = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * k), pixelsHigh: Int(H * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
let card = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: W, height: H), xRadius: 28, yRadius: 28); card.addClip()
rgb(0x1B1C1F).setFill(); card.fill()

let colours = [0x4FA3D9, 0x5DBB75, 0xD9A441, 0xC76BC9, 0xE0705F, 0x4DB8AC], levels: [CGFloat] = [0.30, 0.46, 0.40, 0.62, 0.78, 0.70, 0.86, 0.66, 0.74, 0.52, 0.58, 0.36]
let x0: CGFloat = 860, step: CGFloat = 58, bottom: CGFloat = 60, top: CGFloat = 460
for (i, v) in levels.enumerated() {
    let x = x0 + CGFloat(i) * step, y = bottom + (top - bottom) * v, c = rgb(colours[(i / 2) % 6])
    for t in 0...10 { rgb(0x3A3B40).setFill(); NSRect(x: x - 17, y: bottom + (top - bottom) * CGFloat(t) / 10, width: 9, height: 1.5).fill() }
    rgb(0x0F1012).setFill(); NSBezierPath(roundedRect: NSRect(x: x - 3, y: bottom, width: 6, height: top - bottom), xRadius: 3, yRadius: 3).fill()
    c.setFill(); NSBezierPath(roundedRect: NSRect(x: x - 3, y: bottom, width: 6, height: y - bottom), xRadius: 3, yRadius: 3).fill()
    let r = NSRect(x: x - 20, y: y - 32, width: 40, height: 64), cap = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
    NSGraphicsContext.saveGraphicsState(); let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(0.6); s.shadowBlurRadius = 14; s.shadowOffset = NSSize(width: 0, height: -6); s.set(); rgb(0x8A5A34).setFill(); cap.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState(); cap.addClip()
    NSGradient(colors: [rgb(0x6E4526), rgb(0xA8733F), rgb(0xC08A52), rgb(0x9A6638)], atLocations: [0, 0.4, 0.62, 1], colorSpace: .sRGB)!.draw(in: r, angle: 90)
    for g in 0..<9 {                                     // grain: slow waves, different on every cap
        let p = NSBezierPath(), gx = r.minX + 2 + CGFloat(g) * 4.6, ph = CGFloat(i * 7 + g * 3)
        p.move(to: NSPoint(x: gx, y: r.minY)); for q in stride(from: CGFloat(0), through: 64, by: 4) { p.line(to: NSPoint(x: gx + sin(q / 17 + ph) * 2.2, y: r.minY + q)) }
        rgb(0x4A2C16, g % 3 == 0 ? 0.55 : 0.28).setStroke(); p.lineWidth = g % 3 == 0 ? 1.3 : 0.8; p.stroke()
    }
    rgb(0xF3E6D2).setFill(); NSRect(x: r.minX, y: r.midY - 1.5, width: r.width, height: 3).fill()
    NSGraphicsContext.restoreGraphicsState()
}
func text(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor, _ y: CGFloat, _ kern: CGFloat = 0) { (s as NSString).draw(at: NSPoint(x: 84, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c, .kern: kern]) }
text("Faderwood", 118, .bold, rgb(0xF4F1EC), 236, -3.5)
text("A free music studio for your Mac.", 34, .regular, rgb(0xB9BAC0), 184)
text("Record, play, mix and export.", 34, .regular, rgb(0xB9BAC0), 138)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
