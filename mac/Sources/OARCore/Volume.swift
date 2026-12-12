import Foundation

/// Per-app volume: 100% = unchanged, up to 300% boost (same range as the extension).
public enum Volume {
    public static let minPercent = 0
    public static let maxPercent = 300
    public static let defaultPercent = 100

    public static func clamp(_ percent: Double) -> Int {
        guard percent.isFinite else { return defaultPercent }
        return Int(min(Double(maxPercent), max(Double(minPercent), percent)).rounded())
    }

    public static func gain(_ percent: Int) -> Float { Float(clamp(Double(percent))) / 100 }

    /// Linear up to `knee`, then a tanh curve that approaches ±1 without a hard edge.
    /// Continuous in value and slope at the knee, so boosted audio never clips harshly.
    @inline(__always)
    public static func softClip(_ x: Float, knee: Float = 0.8) -> Float {
        let a = abs(x)
        if a <= knee { return x }
        let y = knee + (1 - knee) * tanhf((a - knee) / (1 - knee))
        return x < 0 ? -y : y
    }
}
