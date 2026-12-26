/// The hardware address of one network adapter, such as 00:00:5E:00:53:01.
public struct MACAddress: Hashable, Sendable, CustomStringConvertible {
    public let bytes: [UInt8]

    /// Accepts the usual ways of writing one: colons, hyphens, dots or no separators.
    /// Refuses addresses that can't belong to a single adapter.
    public init?(_ text: String) {
        let text = text.filter { !$0.isWhitespace }
        let digits: String
        if let separator = text.first(where: { ":-.".contains($0) }) {
            let groups = text.split(separator: separator, omittingEmptySubsequences: false)
            // Windows and macOS write six pairs, some network gear three groups of four.
            guard let width = [6: 2, 3: 4][groups.count] else { return nil }
            // macOS tools such as `arp` drop leading zeros in pairs.
            guard groups.allSatisfy({ $0.count == width || (width == 2 && $0.count == 1) }) else { return nil }
            digits = groups.map { String(repeating: "0", count: width - $0.count) + $0 }.joined()
        } else {
            digits = text
        }
        guard digits.count == 12, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let characters = Array(digits)
        let bytes = stride(from: 0, to: 12, by: 2).compactMap { UInt8(String(characters[$0...($0 + 1)]), radix: 16) }
        // A set lowest bit means a group of adapters; that covers the all-FF address too.
        guard bytes.count == 6, bytes[0] & 1 == 0, bytes.contains(where: { $0 != 0 }) else { return nil }
        self.bytes = bytes
    }

    public var description: String {
        bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16, uppercase: true) }.joined(separator: ":")
    }

    /// The Wake-on-LAN "magic packet": six FF bytes, then the address 16 times.
    public var magicPacket: [UInt8] {
        Array(repeating: 0xFF, count: 6) + Array(repeating: bytes, count: 16).joined()
    }
}

extension MACAddress: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let address = MACAddress(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a hardware address")
        }
        self = address
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
