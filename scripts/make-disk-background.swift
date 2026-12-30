// Draws the window of the disk image: wooden faders, and one lying down that points from the app to Applications.
// Sizes match scripts/disk-layout.py. Usage: swift scripts/make-disk-background.swift <out.png> <1 or 2, pixels per point>
import AppKit
let W: CGFloat = 760, H: CGFloat = 480, k = CGFloat(Double(CommandLine.arguments[2])!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * k), pixelsHigh: Int(H * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func round(_ r: NSRect, _ q: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: q, yRadius: q) }
func kept(_ f: () -> Void) { NSGraphicsContext.saveGraphicsState(); f(); NSGraphicsContext.restoreGraphicsState() }
func shadow(_ a: CGFloat, _ blur: CGFloat, _ dy: CGFloat) { let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(a); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: -dy); s.set() }

/// A fader cap standing at a point, with its own grain.
func cap(_ x: CGFloat, _ y: CGFloat, _ i: Int, lying: Bool = false) {
    kept {
        let t = NSAffineTransform(); t.translateX(by: x, yBy: y); if lying { t.rotate(byDegrees: -90) }; t.concat()
        let r = NSRect(x: -17, y: -27, width: 34, height: 54), p = round(r, 6)
        kept { shadow(0.6, 12, 5); rgb(0x8A5A34).setFill(); p.fill() }
        p.addClip(); NSGradient(colors: [rgb(0x6E4526), rgb(0xA8733F), rgb(0xC08A52), rgb(0x9A6638)], atLocations: [0, 0.4, 0.62, 1], colorSpace: .sRGB)!.draw(in: r, angle: 90)
        for g in 0..<9 {
            let l = NSBezierPath(), gx = r.minX + 2 + CGFloat(g) * 3.9, ph = CGFloat(i * 7 + g * 3)
            l.move(to: NSPoint(x: gx, y: r.minY)); for q in stride(from: CGFloat(0), through: 54, by: 3) { l.line(to: NSPoint(x: gx + sin(q / 15 + ph) * 1.9, y: r.minY + q)) }
            rgb(0x4A2C16, g % 3 == 0 ? 0.55 : 0.28).setStroke(); l.lineWidth = g % 3 == 0 ? 1.1 : 0.7; l.stroke()
        }
        rgb(0xF3E6D2).setFill(); NSRect(x: r.minX, y: -1.25, width: r.width, height: 2.5).fill()
    }
}

rgb(0x1B1C1F).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
// The desk: twelve channels that run up behind everything, set in a wave along the bottom.
let colours = [0x4FA3D9, 0x5DBB75, 0xD9A441, 0xC76BC9, 0xE0705F, 0x4DB8AC], levels: [CGFloat] = [58, 92, 74, 46, 66, 88, 60, 42, 70, 96, 78, 50]
for (i, y) in levels.enumerated() {
    let x = 50 + CGFloat(i) * 60, c = rgb(colours[i / 2])
    for t in 0..<24 { rgb(0x3A3B40, 0.8).setFill(); NSRect(x: x - 15, y: 12 + CGFloat(t) * 20, width: 8, height: 1).fill() }
    rgb(0x0F1012).setFill(); NSRect(x: x - 2.5, y: 0, width: 5, height: H).fill()
    c.setFill(); NSRect(x: x - 2.5, y: 0, width: 5, height: y).fill()
    cap(x, y, i)
}
// Two panels hold the icons. Their labels sit on wood, a tone where both black and white text can be read.
for (i, x) in [CGFloat(190), 570].enumerated() {
    let r = NSRect(x: x - 115, y: 159, width: 230, height: 240)
    kept { shadow(0.55, 22, 8); rgb(0x3B3D44).setFill(); round(r, 20).fill() }
    kept { round(r, 20).addClip(); NSGradient(starting: rgb(0x36383F), ending: rgb(0x4B4E57))!.draw(in: r, angle: 90) }
    rgb(0xFFFFFF, 0.10).setStroke(); let e = round(r.insetBy(dx: 0.5, dy: 0.5), 19.5); e.lineWidth = 1; e.stroke()
    let l = NSRect(x: x - 72, y: 177, width: 144, height: 30)
    kept {
        round(l, 6).addClip(); rgb(0xB07B4A).setFill(); l.fill()
        for g in 0..<7 { let p = NSBezierPath(), gy = l.minY + 2 + CGFloat(g) * 4.6, ph = CGFloat(i * 5 + g * 3); p.move(to: NSPoint(x: l.minX, y: gy)); for q in stride(from: CGFloat(0), through: 144, by: 4) { p.line(to: NSPoint(x: l.minX + q, y: gy + sin(q / 24 + ph) * 1.5)) }; rgb(0x6E4526, 0.35).setStroke(); p.lineWidth = 0.8; p.stroke() }
    }
}
// The fader between them, already on its way.
let y: CGFloat = 285
kept { shadow(0.5, 10, 3); rgb(0x26272B).setFill(); round(NSRect(x: 317, y: y - 34, width: 126, height: 68), 14).fill() }
rgb(0x0F1012).setFill(); round(NSRect(x: 329, y: y - 3, width: 102, height: 6), 3).fill()
rgb(0xD9A441).setFill(); round(NSRect(x: 329, y: y - 3, width: 44, height: 6), 3).fill()
cap(366, y, 4, lying: true)
for i in 0..<3 { let p = NSBezierPath(), x = 402 + CGFloat(i) * 10; p.move(to: NSPoint(x: x, y: y + 7)); p.line(to: NSPoint(x: x + 6, y: y)); p.line(to: NSPoint(x: x, y: y - 7)); p.lineWidth = 2.5; p.lineCapStyle = .round; p.lineJoinStyle = .round; rgb(0xF3E6D2, 0.4 + CGFloat(i) * 0.3).setStroke(); p.stroke() }

let words = NSAttributedString(string: "Drag Faderwood into Applications", attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: rgb(0xF4F1EC)]), s = words.size()
let back = NSRect(x: W / 2 - s.width / 2 - 18, y: 425, width: s.width + 36, height: 38); rgb(0x1B1C1F).setFill(); round(back, 10).fill()
words.draw(at: NSPoint(x: W / 2 - s.width / 2, y: back.midY - s.height / 2))
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
