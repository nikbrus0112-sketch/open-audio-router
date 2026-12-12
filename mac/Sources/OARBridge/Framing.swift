import Foundation

/// Chrome native messaging framing: a 4-byte little-endian length, then UTF-8 JSON.
public enum Framing {
    /// Chrome refuses host→browser messages over 1 MB.
    public static let maxToChrome = 1 << 20

    public static func encode(_ payload: Data) -> Data {
        var n = UInt32(payload.count).littleEndian
        var out = Data(bytes: &n, count: 4)
        out.append(payload)
        return out
    }

    /// Accumulates bytes from arbitrary reads and yields whole messages.
    public struct Decoder {
        var buffer = Data()
        public init() {}

        public mutating func feed(_ bytes: Data) -> [Data] {
            buffer.append(bytes)
            var out: [Data] = []
            while buffer.count >= 4 {
                let start = buffer.startIndex
                let n = Int(UInt32(buffer[start]) | UInt32(buffer[start + 1]) << 8 | UInt32(buffer[start + 2]) << 16 | UInt32(buffer[start + 3]) << 24)
                guard buffer.count >= 4 + n else { break }
                out.append(Data(buffer[(start + 4)..<(start + 4 + n)]))
                buffer.removeSubrange(start..<(start + 4 + n))
            }
            return out
        }
    }
}
