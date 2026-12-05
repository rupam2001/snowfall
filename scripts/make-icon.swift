// Generates Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)

    // macOS icon grid: rounded square with a margin.
    let inset = s * 0.098
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(path); c.setFillColor(CGColor(red: 0.05, green: 0.12, blue: 0.32, alpha: 1)); c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(path); c.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        CGColor(red: 0.10, green: 0.42, blue: 0.82, alpha: 1),
        CGColor(red: 0.05, green: 0.14, blue: 0.40, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(grad, start: CGPoint(x: s / 2, y: s - inset), end: CGPoint(x: s / 2, y: inset), options: [])

    // Snow drift along the bottom.
    c.setFillColor(CGColor(gray: 1, alpha: 0.95))
    c.beginPath()
    c.move(to: CGPoint(x: 0, y: 0))
    c.addLine(to: CGPoint(x: 0, y: s * 0.20))
    c.addCurve(to: CGPoint(x: s * 0.55, y: s * 0.19), control1: CGPoint(x: s * 0.2, y: s * 0.27), control2: CGPoint(x: s * 0.38, y: s * 0.13))
    c.addCurve(to: CGPoint(x: s, y: s * 0.22), control1: CGPoint(x: s * 0.72, y: s * 0.25), control2: CGPoint(x: s * 0.85, y: s * 0.15))
    c.addLine(to: CGPoint(x: s, y: 0))
    c.closePath(); c.fillPath()

    // Snowflake.
    let center = CGPoint(x: s / 2, y: s * 0.575)
    let R = s * 0.27
    c.setStrokeColor(CGColor(gray: 1, alpha: 1))
    c.setLineCap(.round)
    c.setShadow(offset: .zero, blur: s * 0.02, color: CGColor(red: 0.6, green: 0.8, blue: 1, alpha: 0.9))
    for i in 0..<6 {
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: CGFloat(i) * .pi / 3)
        c.setLineWidth(s * 0.036)
        c.move(to: .zero); c.addLine(to: CGPoint(x: 0, y: R)); c.strokePath()
        c.setLineWidth(s * 0.026)
        for (f, len) in [(0.45, 0.30), (0.72, 0.20)] {
            let y = R * CGFloat(f), l = R * CGFloat(len)
            c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: -l * 0.8, y: y + l * 0.8)); c.strokePath()
            c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: l * 0.8, y: y + l * 0.8)); c.strokePath()
        }
        c.restoreGState()
    }
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fillEllipse(in: CGRect(x: center.x - s * 0.03, y: center.y - s * 0.03, width: s * 0.06, height: s * 0.06))
    c.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: dir)
try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try render(base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", dir, "-o", "Resources/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print("Wrote Resources/AppIcon.icns")
