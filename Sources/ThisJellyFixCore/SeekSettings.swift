import Foundation

/// User preferences for the player's skip forward / backward buttons and
/// gestures. Persisted in `UserDefaults` (the store `@AppStorage` writes to)
/// so every surface — transport controls, double tap, keyboard shortcuts and
/// the Lock Screen remote — uses the same step sizes.
public struct SeekSettings: Sendable, Equatable {
    /// Step sizes offered in settings, in seconds.
    public static let options: [Int] = [5, 10, 15, 30, 45, 60]

    public var forwardSeconds: Int
    public var backwardSeconds: Int

    /// Single source of truth for the defaults: `@AppStorage` call sites must
    /// use these instead of repeating the literals.
    public static let defaultForwardSeconds = 30
    public static let defaultBackwardSeconds = 15

    public enum Key {
        public static let forward = "seek.forwardSeconds"
        public static let backward = "seek.backwardSeconds"
    }

    public init(
        forwardSeconds: Int = defaultForwardSeconds,
        backwardSeconds: Int = defaultBackwardSeconds
    ) {
        self.forwardSeconds = Self.sanitize(forwardSeconds, fallback: Self.defaultForwardSeconds)
        self.backwardSeconds = Self.sanitize(backwardSeconds, fallback: Self.defaultBackwardSeconds)
    }

    public static func current(_ defaults: UserDefaults = .standard) -> SeekSettings {
        let forward = defaults.object(forKey: Key.forward) as? Int ?? defaultForwardSeconds
        let backward = defaults.object(forKey: Key.backward) as? Int ?? defaultBackwardSeconds
        return SeekSettings(forwardSeconds: forward, backwardSeconds: backward)
    }

    /// Clamp a stored or user-provided value to the supported range and fall
    /// back to `fallback` when the value is missing or nonsensical.
    public static func sanitize(_ seconds: Int, fallback: Int) -> Int {
        guard seconds > 0 else { return fallback }
        return min(max(seconds, 5), 120)
    }

    /// SF Symbol matching a step button. Only the steps shipped as numbered
    /// glyphs use them; any other (e.g. 5 s) falls back to the plain arrow.
    public static func symbolName(seconds: Int, forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        let numbered: Set<Int> = [10, 15, 30, 45, 60]
        return numbered.contains(seconds) ? "\(base).\(seconds)" : base
    }
}
