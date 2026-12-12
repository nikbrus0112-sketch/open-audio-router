import Foundation

/// Matches Chrome device labels to Core Audio device names. Chrome adds a
/// "Default - " prefix and a transport suffix like " (Bluetooth)"; Core Audio does not.
public enum DeviceNameMatcher {
    static let suffixes = ["built-in", "bluetooth", "virtual", "usb", "hdmi", "displayport", "airplay", "thunderbolt"]

    public static func normalize(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: #"^(default|communications)\s*-\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #" \([0-9a-f]{4}:[0-9a-f]{4}\)$"#, with: "", options: .regularExpression) // USB vid:pid
        for suf in suffixes where s.hasSuffix(" (\(suf))") {
            s = String(s.dropLast(suf.count + 3))
            break
        }
        return s
    }

    /// Exact match first, then normalized. Returns the index into `names`.
    public static func find(_ label: String, in names: [String]) -> Int? {
        guard !label.isEmpty else { return nil }
        if let i = names.firstIndex(of: label) { return i }
        let want = normalize(label)
        return names.firstIndex { normalize($0) == want }
    }
}
