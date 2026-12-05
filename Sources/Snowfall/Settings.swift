import AppKit

/// User-tunable options, persisted in UserDefaults.
final class Settings {
    static let shared = Settings()
    static let didChange = Notification.Name("SnowfallSettingsDidChange")

    enum Intensity: Int, CaseIterable {
        case flurry, light, moderate, heavy, blizzard
        var title: String { ["Flurry", "Light", "Moderate", "Heavy", "Blizzard"][rawValue] }
        /// Flakes spawned per second per 1000 points of screen width.
        var spawnRate: Float { [12, 35, 70, 130, 240][rawValue] }
    }

    enum Wind: Int, CaseIterable {
        case calm, breeze, windy, stormy
        var title: String { ["Calm", "Light Breeze", "Windy", "Stormy"][rawValue] }
        /// Base wind speed in points / second.
        var speed: Float { [6, 22, 55, 110][rawValue] }
    }

    enum Depth: Int, CaseIterable {
        case shallow, medium, deep, huge
        var title: String { ["Shallow", "Medium", "Deep", "Very Deep"][rawValue] }
        var maxHeight: Float { [45, 110, 200, 320][rawValue] }
    }

    enum Melt: Int, CaseIterable {
        case off, slow, natural, fast
        var title: String { ["Never (Keeps Piling Up)", "Slow", "Natural", "Fast"][rawValue] }
        /// Fraction of the depth lost per second (deeper snow melts faster, so the pile levels off).
        var rate: Float { [0, 0.01, 0.022, 0.05][rawValue] }
        /// Constant melt in points per second, so thin snow always disappears eventually.
        var base: Float { [0, 0.03, 0.06, 0.15][rawValue] }
    }

    enum Santa: Int, CaseIterable {
        case off, rare, occasional, frequent
        var title: String { ["Never", "Rarely (≈ every 15 min)", "Occasionally (≈ every 5 min)", "Often (≈ every 90 s)"][rawValue] }
        /// Mean seconds between flights.
        var interval: Double { [0, 900, 300, 90][rawValue] }
    }

    enum Brush: Int, CaseIterable {
        case small, medium, large, huge
        var title: String { ["Small", "Medium", "Large", "Huge"][rawValue] }
        var radius: Float { [14, 28, 50, 85][rawValue] }
    }

    enum Trigger: Int, CaseIterable {
        case option, control, commandOption, shiftOption
        var title: String { ["⌥ Option", "⌃ Control", "⌘⌥ Command-Option", "⇧⌥ Shift-Option"][rawValue] }
        var flags: NSEvent.ModifierFlags {
            switch self {
            case .option: return [.option]
            case .control: return [.control]
            case .commandOption: return [.command, .option]
            case .shiftOption: return [.shift, .option]
            }
        }
    }

    enum Layer: Int, CaseIterable {
        case aboveWindows, desktop
        var title: String { ["Above All Windows", "On Desktop (Behind Windows)"][rawValue] }
    }

    private let d = UserDefaults.standard

    private func int(_ key: String, _ def: Int) -> Int { d.object(forKey: key) == nil ? def : d.integer(forKey: key) }
    private func bool(_ key: String, _ def: Bool) -> Bool { d.object(forKey: key) == nil ? def : d.bool(forKey: key) }
    private func set(_ v: Any, _ key: String) {
        d.set(v, forKey: key)
        NotificationCenter.default.post(name: Settings.didChange, object: self)
    }

    var snowing: Bool { get { bool("snowing", true) } set { set(newValue, "snowing") } }
    var paused: Bool { get { bool("paused", false) } set { set(newValue, "paused") } }
    var accumulate: Bool { get { bool("accumulate", true) } set { set(newValue, "accumulate") } }
    var gusts: Bool { get { bool("gusts", true) } set { set(newValue, "gusts") } }
    var interactionMode: Bool { get { bool("interactionMode", false) } set { set(newValue, "interactionMode") } }
    var showBrush: Bool { get { bool("showBrush", true) } set { set(newValue, "showBrush") } }
    var snowOnWindows: Bool { get { bool("snowOnWindows", true) } set { set(newValue, "snowOnWindows") } }
    var windowShield: Bool { get { bool("windowShield", true) } set { set(newValue, "windowShield") } }
    var tiltEnabled: Bool { get { bool("tiltEnabled", true) } set { set(newValue, "tiltEnabled") } }
    var invertTilt: Bool { get { bool("invertTilt", false) } set { set(newValue, "invertTilt") } }

    var santa: Santa {
        get { Santa(rawValue: int("santa", Santa.occasional.rawValue)) ?? .occasional }
        set { set(newValue.rawValue, "santa") }
    }

    var melt: Melt {
        get { Melt(rawValue: int("melt", Melt.natural.rawValue)) ?? .natural }
        set { set(newValue.rawValue, "melt") }
    }

    var intensity: Intensity {
        get { Intensity(rawValue: int("intensity", Intensity.moderate.rawValue)) ?? .moderate }
        set { set(newValue.rawValue, "intensity") }
    }
    var wind: Wind {
        get { Wind(rawValue: int("wind", Wind.breeze.rawValue)) ?? .breeze }
        set { set(newValue.rawValue, "wind") }
    }
    var depth: Depth {
        get { Depth(rawValue: int("depth", Depth.medium.rawValue)) ?? .medium }
        set { set(newValue.rawValue, "depth") }
    }
    var brush: Brush {
        get { Brush(rawValue: int("brush", Brush.medium.rawValue)) ?? .medium }
        set { set(newValue.rawValue, "brush") }
    }
    var trigger: Trigger {
        get { Trigger(rawValue: int("trigger", Trigger.option.rawValue)) ?? .option }
        set { set(newValue.rawValue, "trigger") }
    }
    var layer: Layer {
        get { Layer(rawValue: int("layer", Layer.aboveWindows.rawValue)) ?? .aboveWindows }
        set { set(newValue.rawValue, "layer") }
    }

    /// True when the cursor should currently carve the snow.
    var scrapingActive: Bool {
        if interactionMode { return true }
        let wanted = trigger.flags
        let current = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
        return current == wanted
    }
}
