import Foundation

/// A height-map of accumulated snow resting on a horizontal surface: the bottom of the
/// screen (ground) or the top edge of a window (ledge). Coordinates are display-local points.
final class SnowPile {
    let colWidth: Float = 2
    let isGround: Bool

    private(set) var originX: Float
    private(set) var baseY: Float
    private(set) var width: Float
    private(set) var count: Int

    /// Snow depth per column.
    var heights: [Float]
    /// 1 where the surface is exposed to the sky, 0 where another window covers it.
    var exposed: [Float]

    /// Snow that left the pile this frame (slid off an end, shaken loose…) – the owner
    /// turns it into falling clumps. x/y are display-local.
    struct Spill { var x: Float; var y: Float; var volume: Float; var vx: Float; var vy: Float }
    private(set) var spills: [Spill] = []

    private var meltVariation: [Float]
    private var sweepToggle = false

    init(originX: Float, baseY: Float, width: Float, isGround: Bool, restoring: [Float]? = nil) {
        self.originX = originX
        self.baseY = baseY
        self.width = max(width, 4)
        self.isGround = isGround
        count = Int(ceil(self.width / 2)) + 1
        heights = [Float](repeating: 0, count: count)
        exposed = [Float](repeating: 1, count: count)
        meltVariation = []
        if let restoring { resample(from: restoring) }
        rebuildMeltVariation()
    }

    // MARK: Geometry

    func moveTo(originX: Float, baseY: Float, width newWidth: Float) {
        self.originX = originX
        self.baseY = baseY
        let w = max(newWidth, 4)
        guard abs(w - width) > 0.5 else { return }
        width = w
        let old = heights
        count = Int(ceil(w / colWidth)) + 1
        heights = [Float](repeating: 0, count: count)
        exposed = [Float](repeating: 1, count: count)
        resample(from: old)
        rebuildMeltVariation()
    }

    private func resample(from old: [Float]) {
        guard old.count > 1 else { return }
        for i in 0..<count {
            let p = Float(i) / Float(max(count - 1, 1)) * Float(old.count - 1)
            let i0 = Int(p), i1 = min(i0 + 1, old.count - 1), f = p - Float(i0)
            heights[i] = old[i0] * (1 - f) + old[i1] * f
        }
    }

    private func rebuildMeltVariation() {
        let knots = (0..<(count / 30 + 2)).map { _ in Float.random(in: 0.45...1.6) }
        meltVariation = (0..<count).map { i in
            let p = Float(i) / 30, k = Int(p), f = p - Float(k)
            let t = f * f * (3 - 2 * f)
            return knots[k] + (knots[k + 1] - knots[k]) * t
        }
    }

    var maxHeight: Float { heights.max() ?? 0 }
    var totalVolume: Float { heights.reduce(0, +) * colWidth }

    @inline(__always) func contains(x: Float) -> Bool { x >= originX && x < originX + width }

    @inline(__always) func column(x: Float) -> Int {
        max(0, min(count - 1, Int((x - originX) / colWidth)))
    }

    /// Absolute (display-local) y of the snow surface at x.
    @inline(__always) func surfaceY(at x: Float) -> Float {
        let c = (x - originX) / colWidth
        let i0 = max(0, min(count - 1, Int(c)))
        let i1 = min(count - 1, i0 + 1)
        let f = max(0, min(1, c - Float(i0)))
        return baseY + heights[i0] * (1 - f) + heights[i1] * f
    }

    @inline(__always) func isExposed(x: Float) -> Bool { exposed[column(x: x)] > 0.5 }

    // MARK: Accumulation

    func deposit(x: Float, volume: Float, drift: Float, maxHeight: Float) {
        let center = column(x: x)
        let clump: Float = Float.random(in: 0...1) < 0.04 ? Float.random(in: 2...4) : Float.random(in: 0.6...1.4)
        var total = volume * clump * drift / colWidth
        if !isGround {
            // Snow barely sticks right at the rounded corners of a window.
            let edgeDist = min(x - originX, originX + width - x)
            total *= max(0.1, min(1, edgeDist / 14))
        }
        let weights: [Float] = [0.05, 0.12, 0.2, 0.26, 0.2, 0.12, 0.05]
        for k in -3...3 {
            let c = center + k
            guard c >= 0 && c < count else { continue }
            let h = heights[c]
            let room = max(0, 1 - h / maxHeight)
            heights[c] = h + total * weights[k + 3] * sqrt(room)
        }
    }

    func clearSpills() { spills.removeAll(keepingCapacity: true) }

    /// Angle-of-repose slumping plus gentle smoothing. On a ledge, snow piled too steeply at
    /// an end tumbles off.
    func relax(dt: Float) {
        let n = count
        guard n > 2 else { return }
        let maxDiff: Float = 1.35 * colWidth
        sweepToggle.toggle()
        for _ in 0..<2 {
            if sweepToggle {
                for i in 0..<(n - 1) { slump(i, i + 1, maxDiff) }
            } else {
                for i in stride(from: n - 2, through: 0, by: -1) { slump(i, i + 1, maxDiff) }
            }
        }
        let k = min(0.25, 1.2 * dt) * 0.25
        var prev = heights[0]
        for i in 1..<(n - 1) {
            let cur = heights[i]
            heights[i] = cur + k * (prev + heights[i + 1] - 2 * cur)
            prev = cur
        }
        if !isGround {
            spillEnd(0, dir: -1, maxDiff: maxDiff)
            spillEnd(n - 1, dir: 1, maxDiff: maxDiff)
        }
    }

    private func spillEnd(_ i: Int, dir: Float, maxDiff: Float) {
        let excess = heights[i] - maxDiff
        guard excess > 0.05 else { return }
        let m = excess * 0.3
        heights[i] -= m
        addSpill(x: originX + Float(i) * colWidth, y: baseY + heights[i], volume: m * colWidth,
                 vx: dir * Float.random(in: 5...25), vy: 0)
    }

    @inline(__always) private func slump(_ a: Int, _ b: Int, _ maxDiff: Float) {
        let d = heights[a] - heights[b]
        if d > maxDiff {
            let m = (d - maxDiff) * 0.3
            heights[a] -= m; heights[b] += m
        } else if d < -maxDiff {
            let m = (-d - maxDiff) * 0.3
            heights[b] -= m; heights[a] += m
        }
    }

    // MARK: Melting

    func naturalMelt(dt: Float, warmth: Float, melt: Settings.Melt) {
        guard melt.rate > 0 else { return }
        // Window ledges are thin and warm – they melt a bit faster than the ground drift.
        let boost: Float = isGround ? 1 : 1.6
        let k = melt.rate * warmth * dt * boost
        let base = melt.base * warmth * dt * boost
        for i in 0..<count {
            let h = heights[i]
            guard h > 0 else { continue }
            heights[i] = max(0, h - (base + k * h) * meltVariation[i])
        }
    }

    /// Fast melt for "Clear All Snow". Returns true while snow remains.
    func meltAway(dt: Float) -> Bool {
        var any = false
        for i in 0..<count where heights[i] > 0 {
            heights[i] = max(0, heights[i] - (heights[i] * 2.2 + 12) * dt)
            if heights[i] > 0 { any = true }
        }
        return any
    }

    // MARK: Tilt sliding

    /// Snow slides downhill when the surface is tilted (radians, + = right side lower) and
    /// pours off the low end.
    func slide(dt: Float, tilt: Float) {
        let s = sin(tilt)
        let friction: Float = 0.07          // ~4° static friction
        let a = abs(s)
        guard a > friction, count > 2 else { return }
        let dir = s > 0 ? 1 : -1
        let speed = (a - friction) * 1100

        // A layer slides as a whole once it is a few points thick; a thin film clings.
        // Velocity depends on the *mean* local depth so neighbouring columns move together
        // (per-column speeds made converging spikes).
        var vel = [Float](repeating: 0, count: count)
        var maxC: Float = 0
        var window: Float = 0
        let r = 4
        for i in 0..<min(r, count) { window += heights[i] }
        for i in 0..<count {
            if i + r < count { window += heights[i + r] }
            if i - r - 1 >= 0 { window -= heights[i - r - 1] }
            let span = Float(min(count - 1, i + r) - max(0, i - r) + 1)
            let mean = window / span
            let grip = min(max((mean - 1.0) / 6, 0), 1)
            let v = speed * grip
            vel[i] = v
            maxC = max(maxC, v * dt / colWidth)
        }
        guard maxC > 0 else { return }
        let substeps = min(12, Int(ceil(maxC / 0.7)))
        let sdt = dt / Float(substeps)

        for _ in 0..<substeps {
            // Upwind transport, iterating from the downhill end so each column moves once.
            var i = dir > 0 ? count - 1 : 0
            for _ in 0..<count {
                let c = min(0.85, vel[i] * sdt / colWidth)
                let moved = heights[i] * c
                if moved > 0 {
                    heights[i] -= moved
                    let j = i + dir
                    if j >= 0 && j < count {
                        heights[j] += moved
                    } else {
                        addSpill(x: originX + (dir > 0 ? width : 0), y: baseY + Float.random(in: 0...max(heights[i], 1)),
                                 volume: moved * colWidth, vx: Float(dir) * speed * Float.random(in: 0.3...0.7),
                                 vy: Float.random(in: 0...40))
                    }
                }
                i -= dir
            }
        }
    }

    // MARK: Disturbance

    /// Removes a fraction of every column (window dragged or shaken) and spills it.
    func shakeOff(fraction: Float, vx: Float, vy: Float) {
        guard fraction > 0 else { return }
        var acc: Float = 0
        for i in 0..<count {
            let m = heights[i] * fraction
            guard m > 0 else { continue }
            heights[i] -= m
            acc += m * colWidth
            // One clump per ~4 columns.
            if acc > 6 || (i % 4 == 0 && acc > 0.5) {
                addSpill(x: originX + Float(i) * colWidth, y: baseY + heights[i] + 1, volume: acc,
                         vx: vx + Float.random(in: -30...30), vy: vy + Float.random(in: 0...60))
                acc = 0
            }
        }
    }

    /// Carves a circular brush (display-local centre). Calls `removed` for each column with
    /// (x, floorY, topY, amount) so the caller can spray particles.
    func carve(cx: Float, cy: Float, r: Float, removed: (Float, Float, Float, Float) -> Void) -> Float {
        let c0 = max(0, Int((cx - r - originX) / colWidth))
        let c1 = min(count - 1, Int((cx + r - originX) / colWidth) + 1)
        guard c0 <= c1 else { return 0 }
        var total: Float = 0
        for c in c0...c1 {
            let x = originX + Float(c) * colWidth
            let dx = x - cx
            guard abs(dx) <= r else { continue }
            let half = sqrt(r * r - dx * dx)
            let floorH = max(0, cy - half - baseY + Float.random(in: -0.6...0.6))
            let h = heights[c]
            guard h > floorH else { continue }
            heights[c] = floorH
            total += (h - floorH) * colWidth
            removed(x, baseY + floorH, baseY + h, h - floorH)
        }
        return total
    }

    /// Adds snow beside a groove (plough berm).
    func addBerm(fromX x: Float, step: Int, cols: Int, amount: Float) {
        let start = column(x: x) + step
        var total: Float = 0
        for k in 0..<cols { total += 1 - Float(k) / Float(cols) }
        for k in 0..<cols {
            let c = start + k * step
            guard c >= 0 && c < count, heights[c] > 0.5 else { continue }
            heights[c] += amount * (1 - Float(k) / Float(cols)) / total
        }
    }

    /// Removes snow at a column (used by wind lifting powder).
    func take(column c: Int, amount: Float) -> Bool {
        guard c >= 0 && c < count, heights[c] > amount + 3 else { return false }
        heights[c] -= amount
        return true
    }

    private func addSpill(x: Float, y: Float, volume: Float, vx: Float, vy: Float) {
        // Merge tiny spills into the previous one to keep particle counts sane.
        if let last = spills.last, abs(last.x - x) < 6, last.volume < 8 {
            spills[spills.count - 1].volume += volume
            return
        }
        spills.append(Spill(x: x, y: y, volume: volume, vx: vx, vy: vy))
    }
}
