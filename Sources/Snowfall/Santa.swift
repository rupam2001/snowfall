import AppKit

/// GPU instance for textured sprites – must match `SpriteInstance` in Shaders.swift (12 floats).
struct SpriteInstance {
    var x: Float, y: Float, w: Float, h: Float
    var rot: Float, cell: Float, flip: Float, alpha: Float
    var r: Float, g: Float, b: Float, cells: Float
}

/// Decides when the sleigh flies and on which display. Shared by all displays.
final class SantaScheduler {
    static let shared = SantaScheduler()

    private var nextFlight: CFTimeInterval = 0
    private var pendingDisplay: CGDirectDisplayID?
    private(set) var flying = false

    /// Called by each display's renderer every frame. Returns true if this display should
    /// start a flight now.
    func shouldStart(display: CGDirectDisplayID, now: CFTimeInterval) -> Bool {
        let freq = Settings.shared.santa
        if nextFlight == 0 {
            // First visit soon after launch.
            nextFlight = now + Double.random(in: 25...45)
        }
        if pendingDisplay == nil && !flying && freq != .off && now >= nextFlight {
            let ids = NSScreen.screens.compactMap(\.displayID)
            pendingDisplay = ids.randomElement()
        }
        if pendingDisplay == display {
            pendingDisplay = nil
            flying = true
            return true
        }
        return false
    }

    func flightEnded(now: CFTimeInterval) {
        flying = false
        let interval = Settings.shared.santa.interval
        nextFlight = now + interval * Double.random(in: 0.6...1.4)
    }

    /// "Send Santa Now": fly over the display under the mouse.
    func sendNow() {
        guard !flying else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        pendingDisplay = screen?.displayID
    }
}

/// One sleigh crossing one display: Santa, a team of reindeer led by Rudolph, reins, and a
/// trail of golden sparkles.
final class SantaFlight {
    private let width: Float
    private let height: Float
    private let dir: Float               // +1 flies right, -1 flies left
    private let size: Float              // reindeer sprite size (points)
    private let speed: Float
    private let y0: Float, amp: Float, wavelength: Float, phase: Float, climb: Float
    private let teamLength: Float
    private let total: Float
    private var s: Float = 0
    private var t: Float = 0
    private(set) var finished = false

    private struct Sparkle { var x, y, vx, vy, life, maxLife, size, seed: Float }
    private var sparkles: [Sparkle] = []
    private var sparkleCarry: Float = 0

    private let reindeerCount = 4
    private var spacing: Float { size * 0.8 }
    private var sleighSize: Float { size * 1.35 }

    init(width: Float, height: Float) {
        self.width = width
        self.height = height
        dir = Bool.random() ? 1 : -1
        size = min(max(height * 0.075, 52), 96)
        y0 = height * Float.random(in: 0.58...0.8)
        amp = height * Float.random(in: 0.025...0.06)
        wavelength = width * Float.random(in: 0.45...0.8)
        phase = Float.random(in: 0...(2 * .pi))
        climb = Float.random(in: -0.08...0.12)
        teamLength = size * 1.0 + Float(4) * size * 0.8 + size
        total = width + teamLength * 2 + 40
        speed = total / Float.random(in: 13...17)
    }

    /// Path position for a distance along the flight, with the heading angle.
    private func path(_ d: Float) -> (x: Float, y: Float, angle: Float) {
        let k = 2 * Float.pi / wavelength
        let x = dir > 0 ? d - teamLength - 20 : width + teamLength + 20 - d
        let y = y0 + amp * sin(d * k + phase) + climb * (d - total / 2)
        let slope = amp * k * cos(d * k + phase) + climb
        return (x, y, atan(slope) * dir)
    }

    func update(dt: Float) {
        t += dt
        s += speed * dt
        if s > total && sparkles.isEmpty { finished = true }

        // Sparkle trail from the runners and the lead reindeer's hooves.
        if s <= total {
            sparkleCarry += dt * 70
            while sparkleCarry >= 1 {
                sparkleCarry -= 1
                let fromSleigh = Float.random(in: 0...1) < 0.7
                let p: SIMD2<Float>
                if fromSleigh {
                    p = point(at: s, local: SantaArt.runnerPoint + SIMD2(Float.random(in: -0.25...0.25), 0), spriteSize: sleighSize)
                } else {
                    let k = Float(Int.random(in: 0..<reindeerCount))
                    p = point(at: s + size + k * spacing, local: SIMD2(Float.random(in: -0.2...0.1), -0.3), spriteSize: size)
                }
                let life = Float.random(in: 1.2...2.6)
                sparkles.append(Sparkle(x: p.x, y: p.y, vx: -dir * Float.random(in: 5...30), vy: Float.random(in: -35 ... -8),
                                        life: life, maxLife: life, size: Float.random(in: 1.6...3.8),
                                        seed: Float.random(in: 0...1)))
            }
        }
        var i = 0
        while i < sparkles.count {
            sparkles[i].x += sparkles[i].vx * dt
            sparkles[i].y += sparkles[i].vy * dt
            sparkles[i].vx *= (1 - dt * 0.6)
            sparkles[i].life -= dt
            if sparkles[i].life <= 0 { sparkles.swapAt(i, sparkles.count - 1); sparkles.removeLast() } else { i += 1 }
        }
    }

    /// Display position of a point given in sprite-local units (relative to the sprite centre,
    /// in units of the sprite size) for a sprite travelling at distance `d`.
    private func point(at d: Float, local: SIMD2<Float>, spriteSize: Float) -> SIMD2<Float> {
        let p = path(d)
        let lx = local.x * dir * spriteSize, ly = local.y * spriteSize
        let c = cos(p.angle), sn = sin(p.angle)
        return SIMD2(p.x + lx * c - ly * sn, p.y + lx * sn + ly * c)
    }

    private func bob(_ k: Int) -> Float { size * 0.05 * sin(t * 8 + Float(k) * 1.3) }

    func appendSprites(into out: inout [SpriteInstance]) {
        guard s <= total + 10 else { return }
        let cells = Float(SantaArt.cellCount)
        func sprite(_ x: Float, _ y: Float, _ w: Float, _ h: Float, rot: Float, cell: Int, flip: Float,
                    alpha: Float = 1, tint: SIMD3<Float> = SIMD3(1, 1, 1)) {
            out.append(SpriteInstance(x: x, y: y, w: w, h: h, rot: rot, cell: Float(cell), flip: flip, alpha: alpha,
                                      r: tint.x, g: tint.y, b: tint.z, cells: cells))
        }
        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, width: Float, tint: SIMD3<Float>) {
            let d = b - a
            let len = (d * d).sum().squareRoot()
            guard len > 0.5 else { return }
            let mid = (a + b) / 2
            sprite(mid.x, mid.y, len, width, rot: atan2(d.y, d.x), cell: SantaArt.solidCell, flip: 1, tint: tint)
        }

        // Reindeer positions (each follows the path, so the team snakes along the curve).
        var harness: [SIMD2<Float>] = []
        var deer: [(x: Float, y: Float, a: Float, d: Float)] = []
        for k in 0..<reindeerCount {
            let d = s + size * 1.0 + Float(k) * spacing
            let p = path(d)
            deer.append((p.x, p.y + bob(k), p.angle, d))
            var h = point(at: d, local: SantaArt.harnessPoint, spriteSize: size)
            h.y += bob(k)
            harness.append(h)
        }
        let hitch = point(at: s, local: SantaArt.hitchPoint, spriteSize: sleighSize)

        // Reins behind everything.
        let rein = SIMD3<Float>(0.62, 0.42, 0.18)
        line(hitch, harness[0], width: 1.6, tint: rein)
        for k in 1..<reindeerCount { line(harness[k - 1], harness[k], width: 1.4, tint: rein) }

        // Reindeer, from the back of the team to the lead.
        for (k, r) in deer.enumerated() {
            let frame = SantaArt.reindeerFrames.lowerBound + (Int(t * 9 + Float(k) * 0.7) % 4)
            sprite(r.x, r.y, size, size, rot: r.a, cell: frame, flip: dir)
        }

        // Rudolph's nose.
        if let lead = deer.last {
            var nose = point(at: lead.d, local: SantaArt.nosePoint, spriteSize: size)
            nose.y += bob(reindeerCount - 1)
            let pulse = 0.85 + 0.15 * sin(t * 6)
            sprite(nose.x, nose.y, size * 0.42 * pulse, size * 0.42 * pulse, rot: 0, cell: SantaArt.glowCell, flip: 1,
                   alpha: 0.9, tint: SIMD3(1, 0.12, 0.08))
            sprite(nose.x, nose.y, size * 0.1, size * 0.1, rot: 0, cell: SantaArt.glowCell, flip: 1,
                   alpha: 1, tint: SIMD3(1, 0.6, 0.5))
        }

        // Santa in the sleigh.
        let sp = path(s)
        let wave = Int(t / 0.35) % 2
        sprite(sp.x, sp.y + size * 0.03 * sin(t * 5), sleighSize, sleighSize, rot: sp.angle,
               cell: SantaArt.sleighFrames.lowerBound + wave, flip: dir)
    }

    func appendSparkles(into out: inout [FlakeInstance]) {
        for p in sparkles {
            let f = p.life / p.maxLife
            let twinkle = 0.55 + 0.45 * sin(t * 14 + p.seed * 40)
            out.append(FlakeInstance(x: p.x, y: p.y, size: p.size * (0.6 + 0.4 * f), rot: p.seed * 3,
                                     alpha: min(1, f * 1.5) * twinkle, shape: FlakeShape.sparkle.rawValue,
                                     soft: 0, seed: p.seed))
        }
    }
}
