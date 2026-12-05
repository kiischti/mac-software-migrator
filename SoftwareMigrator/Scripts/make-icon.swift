// Usage: swift Scripts/make-icon.swift <out.icns>
import AppKit
import CoreGraphics

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    let nsctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsctx
    let ctx = nsctx.cgContext
    ctx.scaleBy(x: s / 1024, y: s / 1024)   // draw in 1024 space, origin bottom-left
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // Background squircle
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: rect, cornerWidth: 824 * 0.225, cornerHeight: 824 * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.30).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor(red: 0.05, green: 0.2, blue: 0.5, alpha: 1).cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    let grad = CGGradient(colorsSpace: cs, colors: [
        NSColor(red: 0.07, green: 0.16, blue: 0.52, alpha: 1).cgColor,
        NSColor(red: 0.05, green: 0.50, blue: 0.62, alpha: 1).cgColor,
        NSColor(red: 0.10, green: 0.72, blue: 0.68, alpha: 1).cgColor] as CFArray, locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 864, y: 100), options: [])
    // subtle top highlight
    let hl = CGGradient(colorsSpace: cs, colors: [NSColor.white.withAlphaComponent(0.18).cgColor,
                                                  NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
    ctx.restoreGState()

    let white = NSColor.white.cgColor
    ctx.setStrokeColor(white); ctx.setLineCap(.round); ctx.setLineJoin(.round)

    // Laptop outline centered at (cx, cy) with screen width w
    func laptop(cx: CGFloat, cy: CGFloat, w: CGFloat, line: CGFloat) {
        let h = w * 0.62
        let screen = CGRect(x: cx - w / 2, y: cy - h / 2 + w * 0.06, width: w, height: h)
        ctx.setLineWidth(line)
        ctx.addPath(CGPath(roundedRect: screen, cornerWidth: w * 0.06, cornerHeight: w * 0.06, transform: nil))
        ctx.strokePath()
        // base
        let by = screen.minY - w * 0.11
        let base = CGMutablePath()
        base.move(to: CGPoint(x: cx - w * 0.57, y: by))
        base.addLine(to: CGPoint(x: cx + w * 0.57, y: by))
        ctx.addPath(base); ctx.strokePath()
    }
    func arrow(from a: CGPoint, to b: CGPoint, line: CGFloat) {
        ctx.setLineWidth(line)
        ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        let ang = atan2(b.y - a.y, b.x - a.x), hl: CGFloat = 36
        for d in [CGFloat.pi * 0.8, -CGFloat.pi * 0.8] {
            ctx.move(to: b)
            ctx.addLine(to: CGPoint(x: b.x + hl * cos(ang + d), y: b.y + hl * sin(ang + d)))
            ctx.strokePath()
        }
    }
    laptop(cx: 285, cy: 700, w: 230, line: 20)
    laptop(cx: 285, cy: 330, w: 230, line: 20)
    laptop(cx: 690, cy: 515, w: 300, line: 26)
    arrow(from: CGPoint(x: 430, y: 665), to: CGPoint(x: 505, y: 580), line: 20)
    arrow(from: CGPoint(x: 430, y: 365), to: CGPoint(x: 505, y: 450), line: 20)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift <out.icns>\n".data(using: .utf8)!); exit(2)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
let iconset = out.deletingLastPathComponent().appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(size: 1024).write(to: out.deletingLastPathComponent().appendingPathComponent("AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run(); p.waitUntilExit()
guard p.terminationStatus == 0 else { exit(1) }
try? fm.removeItem(at: iconset)
print("wrote \(out.path)")
