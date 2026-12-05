import QuartzCore

/// A single wind field shared by every display so gusts sweep across all monitors coherently.
final class WindField {
    static let shared = WindField()

    private(set) var time: Float = 0
    private var lastStamp: CFTimeInterval = 0

    /// Current base wind (points/second, + is rightward).
    private(set) var base: Float = 0
    /// Current gust contribution (points/second).
    private(set) var gust: Float = 0
    /// 0...1 – how strong the current gust is relative to its peak.
    private(set) var gustLevel: Float = 0

    private var gustPeak: Float = 0
    private var gustElapsed: Float = 0
    private var gustDuration: Float = 0
    private var nextGustIn: Float = Float.random(in: 6...14)

    /// Advances the field to the given wall-clock time. Multiple callers per frame are fine.
    func advance(to stamp: CFTimeInterval) {
        if lastStamp == 0 { lastStamp = stamp }
        let dt = Float(min(max(stamp - lastStamp, 0), 0.1))
        guard dt > 0 else { return }
        lastStamp = stamp
        time += dt

        let s = Settings.shared
        let speed = s.wind.speed

        // Slowly wandering prevailing wind that occasionally reverses direction.
        let t = time
        let wander = 0.55 * sin(t * 0.021) + 0.35 * sin(t * 0.057 + 2.0) + 0.25
        let turbulence = 0.22 * sin(t * 0.93) * sin(t * 0.37 + 1.3)
        base = speed * (wander + turbulence)

        // Gust state machine.
        if gustDuration > 0 {
            gustElapsed += dt
            let p = min(gustElapsed / gustDuration, 1)
            // Fast attack, slower release.
            let env = p < 0.3 ? smooth(p / 0.3) : smooth(1 - (p - 0.3) / 0.7)
            gustLevel = env
            gust = gustPeak * env
            if p >= 1 { gustDuration = 0; gust = 0; gustLevel = 0 }
        } else if s.gusts {
            nextGustIn -= dt
            if nextGustIn <= 0 {
                let dir: Float = base == 0 ? (Bool.random() ? 1 : -1) : (base > 0 ? 1 : -1)
                // Gusts usually follow the prevailing wind, sometimes they swirl against it.
                let sign: Float = Float.random(in: 0...1) < 0.8 ? dir : -dir
                gustPeak = sign * max(speed, 25) * Float.random(in: 2.5...5.0)
                gustDuration = Float.random(in: 2.0...5.5)
                gustElapsed = 0
                nextGustIn = Float.random(in: 9...26)
            }
        }
    }

    /// Wind velocity at a point (points/second).
    func at(x: Float, y: Float) -> Float {
        let t = time
        let spatial = Settings.shared.wind.speed * 0.18 * sin(y * 0.011 + t * 0.7) * cos(x * 0.004 - t * 0.3)
        // Gusts arrive as a travelling wave so the front visibly sweeps across the screen.
        let front = 0.72 + 0.28 * sin(x * 0.0035 - t * 2.2 * (gust >= 0 ? 1 : -1))
        return base + gust * front + spatial
    }

    private func smooth(_ x: Float) -> Float {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }
}
