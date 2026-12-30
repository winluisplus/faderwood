// Draws the app icon: three wooden faders, set at different levels. Usage: swift scripts/make-icon.swift <folder.iconset>
// Then: iconutil -c icns <folder.iconset> -o Support/Faderwood.icns
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1]); try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func round(_ r: NSRect, _ q: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: q, yRadius: q) }
func kept(_ f: () -> Void) { NSGraphicsContext.saveGraphicsState(); f(); NSGraphicsContext.restoreGraphicsState() }

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(px) / 1024, t = NSAffineTransform(); t.scale(by: k); t.concat()
    func shadow(_ a: CGFloat, _ blur: CGFloat, _ dy: CGFloat) { let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(a); s.shadowBlurRadius = blur * k; s.shadowOffset = NSSize(width: 0, height: -dy * k); s.set() }
    /// Small icons are drawn again rather than shrunk: a fuller tile, thicker faders on whole pixels, and no grain.
    let small = px <= 64, tiny = px <= 32, least = px <= 16
    func whole(_ v: CGFloat) -> CGFloat { small ? (v * k).rounded() / k : v }
    let edge: CGFloat = tiny ? 1 / k : small ? whole(70) : 100, side = least ? 15 / k : 1024 - edge * 2, tile = NSRect(x: edge, y: least ? 0 : edge, width: side, height: side), corner = tile.width * 0.226
    kept { if !tiny { shadow(0.35, 24, 10) }; rgb(0x17181B).setFill(); round(tile, corner).fill() }
    NSGradient(starting: rgb(small ? 0x202227 : 0x17181B), ending: rgb(small ? 0x41444E : 0x34363E))!.draw(in: round(tile, corner), angle: 90)
    kept {                                                          // a faint light along the edge keeps it apart from a dark desktop
        round(tile, corner).addClip(); let e = round(tile, corner); e.lineWidth = max(8, 1.4 / k)
        rgb(0xFFFFFF, small ? 0.16 : 0.11).setStroke(); e.stroke()
    }
    let w = least ? 3 / k : max(whole(tiny ? 224 : small ? 192 : 164), small ? 2 / k : 0), h = whole(tiny ? 300 : small ? 268 : 240), slot = max(whole(small ? 60 : 36), 1 / k)
    let step = least ? 4 / k : whole(tiny ? 288 : small ? 256 : 226), low = whole(tiny ? 150 : 214), high = whole(tiny ? 874 : 810)
    for (i, v) in [CGFloat(424), 628, 508].enumerated() {
        let left = least ? CGFloat(3 + i * 4) / k : small ? whole(512 - step - w / 2) + CGFloat(i) * step : 512 + CGFloat(i - 1) * step - w / 2, x = left + w / 2, y = small ? whole(v + (v - 512) * 0.35 - h / 2) + h / 2 : v
        let s = NSRect(x: small ? (least ? left + 1 / k : whole(x - slot / 2)) : x - slot / 2, y: low, width: slot, height: high - low), round0 = tiny ? 0 : slot / 2
        rgb(0x0B0C0E).setFill(); round(s, round0).fill()
        rgb([0x4D8FF2, 0xE8B04A, 0xF25C4F][i]).setFill(); round(NSRect(x: s.minX, y: low, width: slot, height: y - low), round0).fill()
        let r = NSRect(x: left, y: y - h / 2, width: w, height: h), cap = round(r, w * (tiny ? 0.14 : 0.19))
        kept { if !tiny { shadow(0.55, 34, 14) }; rgb(0x8A5A34).setFill(); cap.fill() }
        kept {
            cap.addClip()
            NSGradient(colors: [rgb(0x7A4C29), rgb(0xB57C45), rgb(0xD09A5F), rgb(0xA56E3C)].map { small ? $0.blended(withFraction: 0.45, of: rgb(0xCF9558))! : $0 }, atLocations: [0, 0.4, 0.62, 1], colorSpace: .sRGB)!.draw(in: r, angle: 90)
            if !small {
                for g in 0..<7 {                                     // grain: slow waves, different on every cap
                    let l = NSBezierPath(), gx = r.minX + w * (CGFloat(g) + 0.5) / 7, ph = CGFloat(i * 7 + g * 3), deep = g % 3 == 0
                    l.move(to: NSPoint(x: gx, y: r.minY)); for q in stride(from: CGFloat(0), through: h, by: h / 24) { l.line(to: NSPoint(x: gx + sin(q / h * 4 + ph) * w * 0.05, y: r.minY + q)) }
                    rgb(0x4A2C16, deep ? 0.5 : 0.25).setStroke(); l.lineWidth = w * (deep ? 0.03 : 0.018); l.stroke()
                }
                rgb(0xFFE9C8, 0.45).setStroke(); let top = NSBezierPath(); top.move(to: NSPoint(x: r.minX + w * 0.16, y: r.maxY - 3)); top.line(to: NSPoint(x: r.maxX - w * 0.16, y: r.maxY - 3)); top.lineWidth = 5; top.stroke()
            }
            let line = small ? max(whole(26), 1 / k) : 18; rgb(0xFFF3DF).setFill(); NSRect(x: r.minX, y: small ? whole(y - line / 2) : y - line / 2, width: w, height: line).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState(); return rep.representation(using: .png, properties: [:])!
}
for (n, k) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] { try! draw(n * k).write(to: out.appendingPathComponent("icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png")) }
