import CoreGraphics
import Metal

/// Procedurally drawn sprite atlas for the sleigh flight (no bundled images).
/// One row of square cells, each `cellSize` pixels:
///   0–3  reindeer gallop frames (facing right)
///   4–5  Santa in his sleigh (waving arm up / down)
///   6    soft radial glow (tinted, e.g. Rudolph's nose)
///   7    solid white (tinted lines: reins)
enum SantaArt {
    static let cellSize = 256
    static let cellCount = 8
    static let reindeerFrames = 0...3
    static let sleighFrames = 4...5
    static let glowCell = 6
    static let solidCell = 7

    // Key points inside a cell, relative to the cell centre in units of the cell size.
    static let harnessPoint = SIMD2<Float>(Float(150 - 128) / 256, Float(121 - 128) / 256)
    static let nosePoint = SIMD2<Float>(Float(229 - 128) / 256, Float(170 - 128) / 256)
    static let hitchPoint = SIMD2<Float>(Float(212 - 128) / 256, Float(112 - 128) / 256)
    static let runnerPoint = SIMD2<Float>(Float(120 - 128) / 256, Float(44 - 128) / 256)

    static func makeTexture(device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let w = cellSize * cellCount, h = cellSize
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        for f in reindeerFrames {
            cell(ctx, f) { drawReindeer($0, phase: CGFloat(f) / 4 * 2 * .pi) }
        }
        cell(ctx, 4) { drawSleigh($0, wave: 1) }
        cell(ctx, 5) { drawSleigh($0, wave: 0) }
        cell(ctx, glowCell) { c in
            let colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.35), CGColor(gray: 1, alpha: 0)] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.35, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                 endCenter: CGPoint(x: 128, y: 128), endRadius: 124, options: [])
        }
        cell(ctx, solidCell) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }

        guard let data = ctx.data else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
        }
        return tex
    }

    private static func cell(_ ctx: CGContext, _ index: Int, _ draw: (CGContext) -> Void) {
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(index * cellSize), y: 0)
        ctx.clip(to: CGRect(x: 0, y: 0, width: cellSize, height: cellSize))
        draw(ctx)
        ctx.restoreGState()
    }

    // MARK: - Drawing helpers

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func ellipse(_ c: CGContext, _ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat,
                                _ color: CGColor, rot: CGFloat = 0) {
        c.saveGState()
        c.translateBy(x: cx, y: cy)
        c.rotate(by: rot)
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
        c.restoreGState()
    }

    private static func stroke(_ c: CGContext, _ pts: [CGPoint], _ width: CGFloat, _ color: CGColor) {
        guard let first = pts.first else { return }
        c.setStrokeColor(color)
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.beginPath()
        c.move(to: first)
        for p in pts.dropFirst() { c.addLine(to: p) }
        c.strokePath()
    }

    // MARK: - Reindeer

    private static func drawReindeer(_ c: CGContext, phase: CGFloat) {
        let fur = rgb(0.55, 0.35, 0.19)
        let furDark = rgb(0.40, 0.25, 0.13)
        let belly = rgb(0.82, 0.66, 0.48)
        let antler = rgb(0.86, 0.75, 0.57)
        let antlerDark = rgb(0.70, 0.59, 0.43)
        let hoof = rgb(0.16, 0.11, 0.08)

        func leg(_ hip: CGPoint, _ a1: CGFloat, _ bend: CGFloat, _ color: CGColor) {
            // Angles from straight down; positive swings forward (+x).
            let knee = CGPoint(x: hip.x + 32 * sin(a1), y: hip.y - 32 * cos(a1))
            let a2 = a1 + bend
            let foot = CGPoint(x: knee.x + 30 * sin(a2), y: knee.y - 30 * cos(a2))
            stroke(c, [hip, knee], 12, color)
            stroke(c, [knee, foot], 8, color)
            let tip = CGPoint(x: foot.x + 5 * sin(a2), y: foot.y - 5 * cos(a2))
            stroke(c, [foot, tip], 9, hoof)
        }

        // Classic "flying gallop": front legs tucked forward, hind legs stretched back.
        let s = sin(phase), s2 = sin(phase + .pi * 0.5)
        let frontA = 1.05 + 0.35 * s, hindA = -1.15 + 0.3 * s2
        // Far-side legs (darker, slightly out of phase).
        leg(CGPoint(x: 152, y: 108), frontA + 0.25, -1.7, furDark)
        leg(CGPoint(x: 84, y: 112), hindA - 0.2, -0.35, furDark)

        // Tail.
        ellipse(c, 60, 134, 9, 7, rgb(0.97, 0.95, 0.92), rot: 0.4)
        // Body + belly.
        ellipse(c, 118, 122, 60, 27, fur)
        ellipse(c, 115, 108, 46, 11, belly)
        // Near-side legs.
        leg(CGPoint(x: 158, y: 110), frontA, -1.6, fur)
        leg(CGPoint(x: 80, y: 114), hindA, -0.3, fur)

        // Neck and head.
        stroke(c, [CGPoint(x: 156, y: 130), CGPoint(x: 188, y: 166)], 27, fur)
        ellipse(c, 198, 176, 21, 13, fur, rot: -0.3)
        ellipse(c, 219, 169, 12, 9, belly, rot: -0.3)
        ellipse(c, 228, 170, 4, 3.5, rgb(0.15, 0.08, 0.06))              // nose
        ellipse(c, 197, 182, 3, 3, rgb(0.08, 0.05, 0.04))                // eye
        ellipse(c, 197.8, 183, 1, 1, rgb(1, 1, 1))                       // eye glint
        ellipse(c, 183, 188, 9, 4.5, furDark, rot: 0.5)                  // ear

        // Antlers.
        stroke(c, [CGPoint(x: 194, y: 190), CGPoint(x: 190, y: 210), CGPoint(x: 176, y: 228), CGPoint(x: 160, y: 236)], 5, antlerDark)
        stroke(c, [CGPoint(x: 183, y: 218), CGPoint(x: 196, y: 238)], 4, antlerDark)
        stroke(c, [CGPoint(x: 200, y: 189), CGPoint(x: 199, y: 212), CGPoint(x: 188, y: 232), CGPoint(x: 172, y: 244)], 5.5, antler)
        stroke(c, [CGPoint(x: 196, y: 222), CGPoint(x: 212, y: 240)], 4.5, antler)
        stroke(c, [CGPoint(x: 199, y: 208), CGPoint(x: 212, y: 220)], 4, antler)
        stroke(c, [CGPoint(x: 185, y: 236), CGPoint(x: 186, y: 250)], 4, antler)

        // Red harness with golden bells.
        c.saveGState()
        c.setFillColor(rgb(0.78, 0.08, 0.10))
        let band = CGPath(roundedRect: CGRect(x: 144, y: 96, width: 12, height: 54), cornerWidth: 5, cornerHeight: 5, transform: nil)
        c.addPath(band); c.fillPath()
        c.restoreGState()
        stroke(c, [CGPoint(x: 150, y: 140), CGPoint(x: 178, y: 160)], 6, rgb(0.78, 0.08, 0.10))
        for (x, y) in [(150.0, 101.0), (150.0, 116.0), (164.0, 150.0)] {
            ellipse(c, x, y, 4.5, 4.5, rgb(0.98, 0.80, 0.25))
            ellipse(c, x - 1.2, y + 1.2, 1.5, 1.5, rgb(1, 0.97, 0.8))
        }
    }

    // MARK: - Santa & sleigh

    private static func drawSleigh(_ c: CGContext, wave: CGFloat) {
        let red = rgb(0.80, 0.07, 0.09)
        let redDark = rgb(0.58, 0.04, 0.06)
        let gold = rgb(0.97, 0.77, 0.28)
        let white = rgb(0.98, 0.98, 0.98)
        let skin = rgb(0.98, 0.80, 0.68)

        // Sack of presents behind Santa.
        ellipse(c, 70, 140, 40, 38, rgb(0.55, 0.37, 0.20))
        ellipse(c, 62, 150, 22, 20, rgb(0.64, 0.45, 0.26))
        func gift(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rot: CGFloat, _ box: CGColor, _ ribbon: CGColor) {
            c.saveGState()
            c.translateBy(x: x, y: y); c.rotate(by: rot)
            c.setFillColor(box); c.fill(CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            c.setFillColor(ribbon)
            c.fill(CGRect(x: -2.5, y: -h / 2, width: 5, height: h))
            c.fill(CGRect(x: -w / 2, y: -2.5, width: w, height: 5))
            ellipse(c, -5, h / 2 + 2, 6, 3.5, ribbon, rot: 0.5)
            ellipse(c, 5, h / 2 + 2, 6, 3.5, ribbon, rot: -0.5)
            c.restoreGState()
        }
        gift(52, 182, 26, 24, -0.25, rgb(0.15, 0.55, 0.25), rgb(0.85, 0.1, 0.12))
        gift(82, 180, 24, 28, 0.15, rgb(0.20, 0.40, 0.80), gold)
        gift(66, 168, 22, 18, 0.05, rgb(0.92, 0.85, 0.30), rgb(0.80, 0.10, 0.50))

        // Santa's body.
        ellipse(c, 138, 132, 36, 36, red)
        c.setFillColor(rgb(0.1, 0.08, 0.08)); c.fill(CGRect(x: 104, y: 118, width: 70, height: 9))  // belt
        c.setFillColor(gold); c.fill(CGRect(x: 145, y: 116, width: 13, height: 13))
        c.setFillColor(rgb(0.1, 0.08, 0.08)); c.fill(CGRect(x: 149, y: 120, width: 5, height: 5))

        // Waving arm (two poses).
        let shoulder = CGPoint(x: 160, y: 150)
        let elbow = CGPoint(x: 182, y: 166 + 4 * wave)
        let hand = CGPoint(x: 188 + 8 * wave, y: 196 + 6 * wave)
        stroke(c, [shoulder, elbow, hand], 15, red)
        stroke(c, [CGPoint(x: hand.x - 3, y: hand.y - 7), CGPoint(x: hand.x - 1, y: hand.y - 3)], 16, white) // cuff
        ellipse(c, hand.x + 1, hand.y + 4, 8, 8, rgb(0.12, 0.10, 0.10))                                     // mitten

        // Head: face, beard, hat.
        ellipse(c, 150, 184, 16, 16, skin)
        ellipse(c, 161, 178, 4.5, 4, rgb(0.95, 0.55, 0.55, 0.8))         // rosy cheek
        ellipse(c, 158, 188, 2.5, 2.5, rgb(0.1, 0.08, 0.08))             // eye
        for (x, y, r) in [(150.0, 166.0, 15.0), (161.0, 168.0, 11.0), (140.0, 170.0, 11.0), (152.0, 156.0, 11.0), (163.0, 176.0, 7.0)] {
            ellipse(c, x, y, r, r, white)                                 // beard
        }
        ellipse(c, 164, 178, 8, 4, white, rot: -0.2)                      // moustache
        ellipse(c, 168, 182, 4, 3.5, rgb(0.96, 0.66, 0.58))               // nose
        // Hat drooping backwards.
        c.setFillColor(red)
        c.beginPath()
        c.move(to: CGPoint(x: 132, y: 194))
        c.addCurve(to: CGPoint(x: 112, y: 222), control1: CGPoint(x: 128, y: 214), control2: CGPoint(x: 118, y: 224))
        c.addCurve(to: CGPoint(x: 170, y: 196), control1: CGPoint(x: 140, y: 232), control2: CGPoint(x: 166, y: 220))
        c.closePath(); c.fillPath()
        c.setFillColor(white)
        c.addPath(CGPath(roundedRect: CGRect(x: 128, y: 189, width: 46, height: 11), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
        c.fillPath()
        ellipse(c, 110, 219, 7.5, 7.5, white)                             // pom-pom

        // Sleigh body (covers Santa's lap).
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 44, y: 128))
        body.addCurve(to: CGPoint(x: 70, y: 66), control1: CGPoint(x: 40, y: 96), control2: CGPoint(x: 52, y: 70))
        body.addLine(to: CGPoint(x: 186, y: 66))
        body.addCurve(to: CGPoint(x: 222, y: 112), control1: CGPoint(x: 214, y: 66), control2: CGPoint(x: 228, y: 92))
        body.addCurve(to: CGPoint(x: 200, y: 126), control1: CGPoint(x: 220, y: 126), control2: CGPoint(x: 206, y: 130))
        body.addCurve(to: CGPoint(x: 182, y: 104), control1: CGPoint(x: 194, y: 120), control2: CGPoint(x: 194, y: 106))
        body.addLine(to: CGPoint(x: 96, y: 108))
        body.addCurve(to: CGPoint(x: 44, y: 128), control1: CGPoint(x: 74, y: 110), control2: CGPoint(x: 56, y: 120))
        body.closeSubpath()
        c.addPath(body); c.setFillColor(red); c.fillPath()
        // Shading along the bottom.
        c.saveGState()
        c.addPath(body); c.clip()
        c.setFillColor(redDark); c.fill(CGRect(x: 0, y: 60, width: 256, height: 16))
        c.restoreGState()
        c.addPath(body); c.setStrokeColor(gold); c.setLineWidth(4); c.strokePath()
        // Gold swirl.
        c.setStrokeColor(gold); c.setLineWidth(3)
        c.addArc(center: CGPoint(x: 206, y: 112), radius: 7, startAngle: 0, endAngle: .pi * 1.5, clockwise: false)
        c.strokePath()
        stroke(c, [CGPoint(x: 80, y: 88), CGPoint(x: 170, y: 88)], 3, rgb(0.97, 0.77, 0.28, 0.8))

        // Runners and struts.
        stroke(c, [CGPoint(x: 90, y: 66), CGPoint(x: 86, y: 46)], 5, gold)
        stroke(c, [CGPoint(x: 165, y: 66), CGPoint(x: 168, y: 46)], 5, gold)
        c.setStrokeColor(gold); c.setLineWidth(5.5); c.setLineCap(.round)
        c.beginPath()
        c.move(to: CGPoint(x: 50, y: 50))
        c.addCurve(to: CGPoint(x: 66, y: 42), control1: CGPoint(x: 52, y: 44), control2: CGPoint(x: 58, y: 42))
        c.addLine(to: CGPoint(x: 205, y: 42))
        c.addCurve(to: CGPoint(x: 236, y: 64), control1: CGPoint(x: 226, y: 42), control2: CGPoint(x: 238, y: 52))
        c.addCurve(to: CGPoint(x: 222, y: 70), control1: CGPoint(x: 236, y: 72), control2: CGPoint(x: 226, y: 74))
        c.strokePath()
    }
}
