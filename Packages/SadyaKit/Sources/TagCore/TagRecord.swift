import Foundation

/// One NDEF record, the unit every NFC tag stores.
public struct TagRecord: Hashable, Sendable {
    /// The NDEF type name format, 0 to 6.
    public var format: UInt8
    public var type: Data
    public var identifier: Data
    public var payload: Data

    public init(format: UInt8, type: Data, identifier: Data = Data(), payload: Data) {
        self.format = format; self.type = type; self.identifier = identifier; self.payload = payload
    }

    /// Bytes this record takes on a tag.
    public var size: Int {
        2 + (payload.count < 256 ? 1 : 4) + (identifier.isEmpty ? 0 : 1 + identifier.count) + type.count + payload.count
    }

    /// Plain text any phone's NFC app can show.
    public static func text(_ string: String) -> TagRecord {
        TagRecord(format: 1, type: Data("T".utf8), payload: Data([2]) + Data("en".utf8) + Data(string.utf8))
    }

    /// What to call this record when it isn't ours.
    public var summary: String {
        if format == 1, type == Data("T".utf8), let status = payload.first {
            let text = payload.dropFirst(1 + Int(status & 0x3F))
            if let string = String(data: Data(text), encoding: status & 0x80 == 0 ? .utf8 : .utf16) { return "Text: \(string)" }
        }
        if format == 1, type == Data("U".utf8), let code = payload.first,
           let rest = String(data: Data(payload.dropFirst()), encoding: .utf8) {
            return "Link: \(Self.linkPrefixes[code] ?? "")\(rest)"
        }
        let name = String(data: type, encoding: .utf8) ?? ""
        return "\(name.isEmpty ? "Other data" : name), \(payload.count) bytes"
    }

    /// The shortened starts of links that are common on tags.
    private static let linkPrefixes: [UInt8: String] = [
        1: "http://www.", 2: "https://www.", 3: "http://", 4: "https://", 5: "tel:", 6: "mailto:",
    ]
}

extension [TagRecord] {
    public var size: Int { reduce(0) { $0 + $1.size } }
    /// A tag formatted but never used holds nothing, or one empty record.
    public var isBlank: Bool { allSatisfy { $0.format == 0 } }
}
