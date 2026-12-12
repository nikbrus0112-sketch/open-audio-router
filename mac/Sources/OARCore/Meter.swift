import Foundation

/// Level-meter maths, a port of src/lib/meter.js with the same constants.
public enum Meter {
    public static let floorDb = -60.0
    public static let attackMs = 30.0
    public static let releaseMs = 300.0
    public static let peakHoldMs = 1000.0
    public static let peakDecayPerS = 1.0

    public static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for s in samples { sum += Double(s) * Double(s) }
        return (sum / Double(samples.count)).squareRoot()
    }

    public static func toDbfs(_ r: Double) -> Double { r > 0 ? 20 * log10(r) : -.infinity }

    /// -60 dBFS → 0, 0 dBFS → 1, clamped.
    public static func toBar(_ db: Double) -> Double {
        guard db > floorDb else { return 0 } // also false for NaN
        return min(1, (db - floorDb) / -floorDb)
    }

    public static func smooth(_ prev: Double, _ next: Double, dtMs: Double) -> Double {
        let tau = next > prev ? attackMs : releaseMs
        return prev + (next - prev) * (1 - exp(-max(0, dtMs) / tau))
    }

    public struct Peak: Equatable { public var value: Double; public var heldMs: Double }

    public static func peakHold(_ prev: Peak?, _ next: Double, dtMs: Double) -> Peak {
        guard let prev, next < prev.value else { return Peak(value: next, heldMs: 0) }
        let held = prev.heldMs + dtMs
        if held <= peakHoldMs { return Peak(value: prev.value, heldMs: held) }
        let decayMs = min(dtMs, held - peakHoldMs)
        return Peak(value: max(next, prev.value - decayMs / 1000 * peakDecayPerS), heldMs: held)
    }
}
