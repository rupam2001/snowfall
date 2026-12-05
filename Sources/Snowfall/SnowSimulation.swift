import Foundation
import CoreGraphics

/// GPU instance layout – must match `FlakeInstance` in Shaders.swift (8 floats).
struct FlakeInstance {
    var x: Float, y: Float, size: Float, rot: Float
    var alpha: Float, shape: Float, soft: Float, seed: Float
}

enum FlakeShape: Float {
    case soft = 0, dendrite = 1, plate = 2, ring = 3, needle = 4, shovel = 5, sparkle = 6
}

private struct Flake {
    var x: Float, y: Float
    var vx: Float, vy: Float
    var size: Float          // radius in points
    var rot: Float, spin: Float
    var depth: Float         // 0 = far away, 1 = close to the glass
    var phase: Float, swayAmp: Float, swayFreq: Float
    var shape: FlakeShape
    var alpha: Float
    var seed: Float
    var debris: Bool         // ballistic fragment (scraped, shaken, spilled)
    var life: Float, maxLife: Float
    var deposits: Bool       // adds to a pile when it lands
    var volume: Float = 0    // snow carried by a falling clump (0 = use flake size)
}

/// Snow simulation for one display: falling particles, the ground pile along the bottom of the
/// screen and a ledge pile on top of every visible window. Display-local points, origin bottom-left.
final class SnowSimulation {
    let width: Float
    let height: Float

    let ground: SnowPile
    private var ledges: [Int: SnowPile] = [:]
    private var ledgeList: [SnowPile] = []
    private var dormant: [Int: (heights: [Float], at: Float)] = [:]
    private var trackerGeneration = -1
    /// Window bodies (display-local, x0, x1, bottom, top) that snow can't pass through.
    private var shields: [(x0: Float, x1: Float, y0: Float, y1: Float)] = []

    /// Global frame of the display (AppKit coordinates) – updated by the renderer.
    var screenFrame: CGRect
    var visibleTop: CGFloat

    private var flakes: [Flake] = []
    private var spawnCarry: Float = 0
    private var time: Float = 0

    private var driftNoise: [Float]
    private var driftOffset: Float = 0

    private var tilt: Float = 0
    private var shakeCooldown: Float = 0
    private var melting = false

    // Shovel
    private var lastMouse: CGPoint?
    private(set) var shovelVisible = false
    private var shovelPos = CGPoint.zero
    private var shovelAngle: Float = 0.35
    private var shovelDir: Float = 1
    private var shovelLoad: Float = 0

    private let maxFlakes = 7000
    private let maxDebris = 2500

    init(screenFrame: CGRect, visibleTop: CGFloat, restoring previous: [Float]? = nil) {
        self.screenFrame = screenFrame
        self.visibleTop = visibleTop
        width = Float(screenFrame.width)
        height = Float(screenFrame.height)
        ground = SnowPile(originX: 0, baseY: 0, width: width, isGround: true, restoring: previous)
        driftNoise = (0..<64).map { _ in Float.random(in: -1...1) }
        prewarm()
    }

    // MARK: - Public API

    func clearSnow() { melting = true }

    /// Piles to draw this frame.
    var visiblePiles: [SnowPile] {
        var out: [SnowPile] = []
        if ground.maxHeight > 0.15 { out.append(ground) }
        for p in ledgeList where p.maxHeight > 0.15 { out.append(p) }
        return out
    }

    func step(dt rawDt: Float, mouse: CGPoint?, scraping: Bool, tilt: Float = 0, shake: Float = 0) {
        let s = Settings.shared
        let dt = min(rawDt, 1.0 / 20.0)
        time += dt
        self.tilt = tilt
        let wind = WindField.shared

        syncLedges()

        if s.snowing { spawn(dt: dt) }
        driftOffset += dt * (0.015 + wind.base * 0.0004)

        updateFlakes(dt: dt)

        let piles = [ground] + ledgeList
        if melting {
            var any = false
            for p in piles where p.meltAway(dt: dt) { any = true }
            if !any { melting = false }
        } else if s.accumulate || !piles.allSatisfy({ $0.maxHeight == 0 }) {
            let warmth = 0.75 + 0.5 * sin(time * 2 * .pi / 360) + 0.15 * sin(time * 2 * .pi / 97)
            for p in piles {
                p.clearSpills()
                p.naturalMelt(dt: dt, warmth: warmth, melt: s.melt)
                p.slide(dt: dt, tilt: tilt)
                p.relax(dt: dt)
            }
            if shake > 0.35 { shakeLoose(dt: dt, energy: shake) }
            if wind.gustLevel > 0.45 { blowOffSurface(dt: dt, level: wind.gustLevel) }
            for p in piles { emitSpills(p) }
        }

        handleShovel(mouse: mouse, scraping: scraping, dt: dt)
    }

    /// Instances for rendering (flakes + shovel).
    func buildInstances(into out: inout [FlakeInstance]) {
        out.removeAll(keepingCapacity: true)
        for f in flakes {
            let sway = f.debris ? 0 : f.swayAmp * sin(time * f.swayFreq + f.phase)
            out.append(FlakeInstance(
                x: f.x + sway, y: f.y, size: f.size, rot: f.rot,
                alpha: f.alpha, shape: f.shape.rawValue,
                soft: f.debris ? 0.55 : (1 - f.depth) * 0.9,
                seed: f.seed))
        }
        if shovelVisible && Settings.shared.showBrush {
            let r = Settings.shared.brush.radius
            let size = r * 1.9
            // Put the middle of the blade on the cursor.
            let offset = size * 0.62
            let cx = Float(shovelPos.x) - offset * sin(shovelAngle)
            let cy = Float(shovelPos.y) + offset * cos(shovelAngle)
            out.append(FlakeInstance(
                x: cx, y: cy, size: size, rot: shovelAngle,
                alpha: 1, shape: FlakeShape.shovel.rawValue, soft: min(shovelLoad, 1), seed: 0))
        }
    }

    // MARK: - Window ledges

    private func syncLedges() {
        let s = Settings.shared
        let tracker = WindowTracker.shared
        guard tracker.generation != trackerGeneration else { return }
        trackerGeneration = tracker.generation

        // Windows act as shields: snow stops at their top and never falls across their face.
        if s.windowShield, s.layer == .aboveWindows {
            shields = tracker.windows.compactMap { w in
                let f = w.frame.intersection(screenFrame)
                guard !f.isNull, f.width > 40, f.height > 20 else { return nil }
                return (Float(f.minX - screenFrame.minX), Float(f.maxX - screenFrame.minX),
                        Float(f.minY - screenFrame.minY), Float(f.maxY - screenFrame.minY - 4))
            }
        } else {
            shields = []
        }

        guard s.snowOnWindows, s.layer == .aboveWindows else {
            for (id, p) in ledges { dormant[id] = (p.heights, time) }
            ledges.removeAll(); ledgeList.removeAll()
            return
        }

        var seen = Set<Int>()
        for (index, w) in tracker.windows.enumerated() {
            let top = w.frame.maxY
            guard w.frame.midX >= screenFrame.minX, w.frame.midX < screenFrame.maxX,
                  top > screenFrame.minY + 60, top <= visibleTop + 2 else { continue }
            let inset: CGFloat = 8
            let x0 = max(w.frame.minX + inset, screenFrame.minX) - screenFrame.minX
            let x1 = min(w.frame.maxX - inset, screenFrame.maxX) - screenFrame.minX
            guard x1 - x0 > 40 else { continue }
            let baseY = Float(top - screenFrame.minY)

            let pile: SnowPile
            if let existing = ledges[w.id] {
                pile = existing
                let dx = Float(x0) - pile.originX, dy = baseY - pile.baseY
                let moved = sqrt(dx * dx + dy * dy)
                if moved > 2.5 {
                    // Dragging a window jolts snow off; it is left behind and falls.
                    let fraction = min(0.75, (moved - 2.5) / 90)
                    pile.shakeOff(fraction: fraction, vx: -dx * 6, vy: max(0, dy * 4))
                    emitSpills(pile)
                    pile.clearSpills()
                }
                pile.moveTo(originX: Float(x0), baseY: baseY, width: Float(x1 - x0))
            } else {
                pile = SnowPile(originX: Float(x0), baseY: baseY, width: Float(x1 - x0), isGround: false,
                                restoring: dormant.removeValue(forKey: w.id)?.heights)
                ledges[w.id] = pile
            }
            seen.insert(w.id)

            // Mark the parts of the top edge hidden behind windows in front.
            let gy = top + 3
            for c in 0..<pile.count {
                let gx = screenFrame.minX + CGFloat(pile.originX + Float(c) * pile.colWidth)
                pile.exposed[c] = tracker.isCovered(CGPoint(x: gx, y: gy), inFrontOf: index) ? 0 : 1
            }
        }

        // Windows that vanished (closed, minimised, other Space): remember their snow for a while.
        for (id, p) in ledges where !seen.contains(id) {
            if p.maxHeight > 0.2 { dormant[id] = (p.heights, time) }
            ledges.removeValue(forKey: id)
        }
        dormant = dormant.filter { time - $0.value.at < 900 }
        ledgeList = Array(ledges.values)
    }

    // MARK: - Spawning

    private func prewarm() {
        let count = Int(Settings.shared.intensity.spawnRate * width / 1000 * (height / 75))
        for _ in 0..<min(count, maxFlakes / 2) {
            var f = makeFlake()
            f.y = Float.random(in: 0...height)
            flakes.append(f)
        }
    }

    private func spawn(dt: Float) {
        let rate = Settings.shared.intensity.spawnRate * width / 1000
        spawnCarry += rate * dt
        while spawnCarry >= 1 {
            spawnCarry -= 1
            if flakes.count < maxFlakes { flakes.append(makeFlake()) }
        }
    }

    private func makeFlake() -> Flake {
        let depth = pow(Float.random(in: 0...1), 1.6)
        let size = 1.1 + 5.6 * pow(depth, 1.4) + Float.random(in: 0...1.2)
        let shape: FlakeShape
        let r = Float.random(in: 0...1)
        if depth < 0.3 {
            shape = .soft
        } else if depth < 0.6 {
            shape = r < 0.55 ? .soft : (r < 0.8 ? .plate : .dendrite)
        } else {
            shape = r < 0.25 ? .soft : (r < 0.45 ? .plate : (r < 0.48 ? .needle : .dendrite))
        }
        let spins = shape != .soft && Float.random(in: 0...1) < 0.8
        return Flake(
            x: Float.random(in: -20...(width + 20)),
            y: height + size + Float.random(in: 0...30),
            vx: 0, vy: -20,
            size: size,
            rot: Float.random(in: 0...(2 * .pi)),
            spin: spins ? Float.random(in: -1.8...1.8) : 0,
            depth: depth,
            phase: Float.random(in: 0...(2 * .pi)),
            swayAmp: Float.random(in: 2...(8 + 10 * depth)),
            swayFreq: Float.random(in: 0.6...1.8),
            shape: shape,
            alpha: 0.4 + 0.6 * depth,
            seed: Float.random(in: 0...1),
            debris: false, life: -1, maxLife: -1,
            deposits: true)
    }

    private func makeClump(x: Float, y: Float, volume: Float, vx: Float, vy: Float) -> Flake {
        let life: Float = 6
        return Flake(
            x: x, y: y, vx: vx, vy: vy,
            size: min(max(sqrt(volume) * 0.9, 1.0), 5.0),
            rot: Float.random(in: 0...6), spin: Float.random(in: -5...5),
            depth: 1, phase: 0, swayAmp: 0, swayFreq: 0,
            shape: .soft, alpha: 0.97, seed: Float.random(in: 0...1),
            debris: true, life: life, maxLife: life, deposits: true, volume: volume)
    }

    private func makeFragment(x: Float, y: Float, vx: Float, vy: Float, size: Float, life: Float) -> Flake {
        Flake(
            x: x, y: y, vx: vx, vy: vy, size: size,
            rot: Float.random(in: 0...6), spin: Float.random(in: -6...6),
            depth: 1, phase: 0, swayAmp: 0, swayFreq: 0,
            shape: Float.random(in: 0...1) < 0.8 ? .soft : .plate,
            alpha: 0.95, seed: Float.random(in: 0...1),
            debris: true, life: life, maxLife: life, deposits: false)
    }

    /// Turns snow that left a pile into falling clumps that land (and pile up) further down.
    private func emitSpills(_ pile: SnowPile) {
        var budget = maxDebris - debrisCount()
        for s in pile.spills {
            var v = s.volume
            while v > 0.05 && budget > 0 {
                let part = min(v, Float.random(in: 3...10))
                v -= part
                budget -= 1
                flakes.append(makeClump(x: s.x + Float.random(in: -2...2), y: s.y + Float.random(in: 0...2),
                                        volume: part, vx: s.vx + Float.random(in: -15...15),
                                        vy: s.vy + Float.random(in: -10...20)))
            }
        }
    }

    // MARK: - Particle update

    /// The topmost exposed surface crossed between two heights at x, or nil.
    @inline(__always)
    private func landing(x: Float, from oldY: Float, to newY: Float, ledgesToo: Bool) -> SnowPile? {
        if ledgesToo {
            for p in ledgeList where p.contains(x: x) {
                let top = p.surfaceY(at: x)
                if oldY >= top - 1 && newY <= top && p.isExposed(x: x) { return p }
            }
        }
        return newY <= ground.surfaceY(at: x) ? ground : nil
    }

    @inline(__always)
    private func isShielded(_ x: Float, _ y: Float) -> Bool {
        for r in shields where x >= r.x0 && x <= r.x1 && y >= r.y0 && y <= r.y1 { return true }
        return false
    }

    private func updateFlakes(dt: Float) {
        let wind = WindField.shared
        let accumulate = Settings.shared.accumulate && !melting
        let maxH = Settings.shared.depth.maxHeight
        let ledgeMax = min(maxH * 0.3, 40)
        let gustLift = wind.gustLevel
        let gx = sin(tilt), gy = cos(tilt)

        var i = 0
        while i < flakes.count {
            var f = flakes[i]
            var remove = false
            let shielded = !shields.isEmpty

            if f.debris {
                let oldBottom = f.y - f.size * 0.5
                f.vy -= 430 * gy * dt
                f.vx += 430 * gx * dt
                f.vx += (wind.at(x: f.x, y: f.y) * 0.3 - f.vx) * min(1, dt * 0.8)
                f.x += f.vx * dt
                f.y += f.vy * dt
                f.rot += f.spin * dt
                f.life -= dt
                if f.volume == 0 { f.alpha = max(0, f.life / f.maxLife) * 0.95 }
                if f.vy < 0, f.x >= 0, f.x < width,
                   let pile = landing(x: f.x, from: oldBottom, to: f.y - f.size * 0.5, ledgesToo: true) {
                    if f.deposits && accumulate {
                        pile.deposit(x: f.x, volume: f.volume, drift: 1, maxHeight: pile.isGround ? maxH : ledgeMax)
                        remove = true
                    } else {
                        // Lands and melts away.
                        f.y = pile.surfaceY(at: f.x) + f.size * 0.5
                        f.vx = 0; f.vy = 0
                        f.life = min(f.life, 0.2)
                        f.volume = 0
                    }
                }
                if f.life <= 0 || f.y < -20 || f.x < -60 || f.x > width + 60 { remove = true }
                if shielded, !remove, isShielded(f.x, f.y) { remove = true }
            } else {
                let oldBottom = f.y - f.size * 0.3
                let lightness = max(0.35, 1.25 - f.size / 10)
                let parallax = 0.3 + 0.7 * f.depth
                let targetVx = wind.at(x: f.x, y: f.y) * parallax * lightness
                f.vx += (targetVx - f.vx) * min(1, dt * 1.6)

                var terminal = (26 + f.size * 8) * (0.45 + 0.55 * f.depth)
                terminal *= (1 - 0.35 * gustLift * lightness)
                f.vy += (-terminal - f.vy) * min(1, dt * 2.2)
                // When the Mac is tilted, "down" tilts too.
                f.vx += gx * terminal * 2.2 * dt

                f.x += f.vx * dt
                f.y += f.vy * dt
                f.rot += (f.spin + f.vx * 0.004) * dt

                if f.x < -30 { f.x += width + 60 } else if f.x > width + 30 { f.x -= width + 60 }

                if accumulate && f.x >= 0 && f.x < width {
                    let sway = f.swayAmp * sin(time * f.swayFreq + f.phase)
                    let px = min(max(f.x + sway, 0), width - 1)
                    // Distant flakes fall "behind" windows; nearer ones settle on them.
                    if let pile = landing(x: px, from: oldBottom, to: f.y - f.size * 0.3, ledgesToo: f.depth > 0.25 || shielded) {
                        if f.deposits {
                            let drift = pile.isGround ? driftFactor(at: px) : 1
                            pile.deposit(x: px, volume: 0.32 * f.size * f.size, drift: drift,
                                         maxHeight: pile.isGround ? maxH : ledgeMax)
                        }
                        remove = true
                    }
                } else if f.y < -f.size * 2 {
                    remove = true
                }
                if shielded, !remove, isShielded(f.x, f.y) { remove = true }
            }

            if remove {
                flakes[i] = flakes[flakes.count - 1]
                flakes.removeLast()
            } else {
                flakes[i] = f
                i += 1
            }
        }
    }

    private func driftFactor(at x: Float) -> Float {
        let n = driftNoise.count
        let p = x / 180 + driftOffset
        let i = Int(floor(p))
        let f = p - floor(p)
        let a = driftNoise[((i % n) + n) % n]
        let b = driftNoise[(((i + 1) % n) + n) % n]
        let t = f * f * (3 - 2 * f)
        let noise = a + (b - a) * t
        let edge = 0.9 * exp(-x / 70) + 0.9 * exp(-(width - x) / 70)
        return max(0.15, 1 + 0.55 * noise + edge)
    }

    // MARK: - Disturbances

    /// A jolt knocks snow loose: powder jumps off the ground drift and ledges shed clumps.
    private func shakeLoose(dt: Float, energy: Float) {
        shakeCooldown -= dt
        guard shakeCooldown <= 0 else { return }
        shakeCooldown = 0.08
        let strength = min((energy - 0.35) * 2, 1.5)
        for p in ledgeList { p.shakeOff(fraction: min(0.5, strength * 0.35), vx: sin(tilt) * 120, vy: 60 * strength) }

        var budget = min(Int(strength * width / 1000 * 140), maxDebris - debrisCount())
        while budget > 0 {
            budget -= 1
            let c = Int.random(in: 0..<ground.count)
            let h = ground.heights[c]
            let lost = min(h, Float.random(in: 0.5...2.5) * strength)
            guard h > 2, ground.take(column: c, amount: 0) else { continue }
            ground.heights[c] -= lost
            flakes.append(makeFragment(
                x: Float(c) * ground.colWidth, y: h,
                vx: Float.random(in: -90...90) + sin(tilt) * 200,
                vy: Float.random(in: 80...260) * strength,
                size: Float.random(in: 0.9...3.0), life: Float.random(in: 0.5...1.2)))
        }
    }

    /// Strong gusts lift powder off the drifts; it re-lands somewhere downwind.
    private func blowOffSurface(dt: Float, level: Float) {
        guard flakes.count < maxFlakes else { return }
        let count = Int(level * level * width / 1000 * 90 * dt + Float.random(in: 0...1))
        for _ in 0..<count {
            let pile = (ledgeList.isEmpty || Bool.random()) ? ground : ledgeList.randomElement()!
            let c = Int.random(in: 0..<pile.count)
            guard pile.exposed[c] > 0.5, pile.take(column: c, amount: 0.35) else { continue }
            let x = pile.originX + Float(c) * pile.colWidth
            let y = pile.baseY + pile.heights[c]
            let wind = WindField.shared.at(x: x, y: y)
            flakes.append(Flake(
                x: x, y: y + 1,
                vx: wind * 0.8, vy: Float.random(in: 25...90),
                size: Float.random(in: 0.8...1.8),
                rot: 0, spin: 0, depth: 0.9,
                phase: Float.random(in: 0...(2 * .pi)), swayAmp: 2, swayFreq: 1.3,
                shape: .soft, alpha: 0.8, seed: Float.random(in: 0...1),
                debris: false, life: -1, maxLife: -1, deposits: true))
        }
    }

    // MARK: - Shovel

    private func handleShovel(mouse: CGPoint?, scraping: Bool, dt: Float) {
        shovelLoad = max(0, shovelLoad - dt * 0.6)
        guard let mouse, mouse.x >= 0, mouse.y >= 0,
              Float(mouse.x) <= width, Float(mouse.y) <= height else {
            shovelVisible = false
            lastMouse = nil
            return
        }
        shovelPos = mouse
        shovelVisible = scraping
        guard scraping else { lastMouse = nil; return }

        let from = lastMouse ?? mouse
        lastMouse = mouse
        let radius = Settings.shared.brush.radius
        let ax = Float(from.x), ay = Float(from.y)
        let bx = Float(mouse.x), by = Float(mouse.y)
        let dx = bx - ax, dy = by - ay
        let dist = sqrt(dx * dx + dy * dy)
        let velX = dt > 0 ? dx / dt : 0
        let velY = dt > 0 ? dy / dt : 0

        // The handle trails behind the stroke (positive angle = handle leaning left).
        if abs(velX) > 40 { shovelDir = velX > 0 ? 1 : -1 }
        let target = max(-0.95, min(0.95, velX * 0.0012 + 0.35 * shovelDir))
        shovelAngle += (target - shovelAngle) * min(1, dt * 9)

        let steps = max(1, Int(dist / (radius * 0.25)))
        var removed: Float = 0
        for s in 1...steps {
            let t = Float(s) / Float(steps)
            let cx = ax + dx * t, cy = ay + dy * t
            removed += carve(pile: ground, cx: cx, cy: cy, r: radius, dirX: dx, velX: velX, velY: velY)
            for p in ledgeList where cx + radius >= p.originX && cx - radius <= p.originX + p.width {
                removed += carve(pile: p, cx: cx, cy: cy, r: radius, dirX: dx, velX: velX, velY: velY)
            }
        }
        shovelLoad = min(1, shovelLoad + removed / (radius * radius * 1.2))
    }

    private func carve(pile: SnowPile, cx: Float, cy: Float, r: Float, dirX: Float, velX: Float, velY: Float) -> Float {
        var budget = maxDebris - debrisCount()
        let total = pile.carve(cx: cx, cy: cy, r: r) { x, floorY, topY, amount in
            var n = Int(amount * 0.35 + Float.random(in: 0...1))
            while n > 0 && budget > 0 {
                n -= 1; budget -= 1
                let away = (x - cx) / r
                flakes.append(makeFragment(
                    x: x + Float.random(in: -1...1),
                    y: Float.random(in: floorY...max(topY, floorY + 0.1)),
                    vx: away * Float.random(in: 40...150) + velX * 0.18 + Float.random(in: -30...30),
                    vy: Float.random(in: 70...240) + max(0, velY) * 0.15,
                    size: Float.random(in: 0.7...2.6),
                    life: Float.random(in: 0.45...1.3)))
            }
        }
        guard total > 0 else { return 0 }
        // Plough: some displaced snow piles into berms beside the groove.
        let berm = total * 0.3 / pile.colWidth
        let cols = max(2, Int(r * 0.6 / pile.colWidth))
        let rightShare: Float = dirX > 0.5 ? 0.75 : (dirX < -0.5 ? 0.25 : 0.5)
        pile.addBerm(fromX: cx + r, step: 1, cols: cols, amount: berm * rightShare)
        pile.addBerm(fromX: cx - r, step: -1, cols: cols, amount: berm * (1 - rightShare))
        return total
    }

    private func debrisCount() -> Int {
        var n = 0
        for f in flakes where f.debris { n += 1 }
        return n
    }
}
