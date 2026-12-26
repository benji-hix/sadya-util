import Foundation

public enum DNSRecordType: UInt16, CaseIterable, Identifiable, Sendable {
    case a = 1, ns = 2, cname = 5, soa = 6, ptr = 12, mx = 15, txt = 16, aaaa = 28, srv = 33

    public var id: UInt16 { rawValue }
    public var title: String { String(describing: self).uppercased() }

    /// Asked for together when looking up a name.
    public static let common: [Self] = [.a, .aaaa, .cname, .mx, .ns, .txt]
}

public struct DNSRecord: Hashable, Sendable {
    public let name: String
    public let type: DNSRecordType
    /// Seconds the answer may be reused.
    public let timeToLive: UInt32
    public let value: String

    public init(name: String, type: DNSRecordType, timeToLive: UInt32, value: String) {
        self.name = name; self.type = type; self.timeToLive = timeToLive; self.value = value
    }

    /// The readable form of a record's data, or nil when it is damaged.
    static func value(_ type: DNSRecordType, _ data: [UInt8]) -> String? {
        var reader = Reader(data: data)
        let text: String?
        switch type {
        case .a, .aaaa:
            guard data.count == (type == .a ? 4 : 16) else { return nil }
            return IPAddress(bytes: data)?.description
        case .ns, .cname, .ptr:
            text = reader.name()
        case .mx:
            guard let preference = reader.number(2), let host = reader.name() else { return nil }
            text = "\(preference) \(host)"
        case .srv:
            guard let priority = reader.number(2), let weight = reader.number(2), let port = reader.number(2),
                  let host = reader.name() else { return nil }
            text = "\(priority) \(weight) \(port) \(host)"
        case .soa:
            guard let server = reader.name(), let contact = reader.name() else { return nil }
            var numbers: [String] = []
            for _ in 0..<5 {
                guard let number = reader.number(4) else { return nil }
                numbers.append(String(number))
            }
            text = ([server, contact] + numbers).joined(separator: " ")
        case .txt:
            var joined: [UInt8] = []
            while !reader.isAtEnd {
                guard let count = reader.number(1), let part = reader.take(count) else { return nil }
                joined += part
            }
            text = readable(joined)
        }
        return reader.isAtEnd ? text : nil
    }

    /// Text from the network, with anything that could disturb a screen escaped.
    public static func readable(_ bytes: some Sequence<UInt8>) -> String {
        String(decoding: Array(bytes), as: UTF8.self).unicodeScalars.reduce(into: "") { text, scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: text += "\\u{\(String(scalar.value, radix: 16))}"
            default: text.unicodeScalars.append(scalar)
            }
        }
    }

    private struct Reader {
        let data: [UInt8]
        var position = 0
        var isAtEnd: Bool { position == data.count }

        mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count <= data.count - position else { return nil }
            defer { position += count }
            return data[position..<(position + count)]
        }
        mutating func number(_ count: Int) -> Int? { take(count)?.reduce(0) { $0 << 8 | Int($1) } }

        /// The system hands names over uncompressed, so pointers are refused.
        mutating func name() -> String? {
            var labels: [String] = []
            while true {
                guard let count = number(1), count < 64 else { return nil }
                if count == 0 { return labels.isEmpty ? "." : labels.joined(separator: ".") }
                guard let label = take(count) else { return nil }
                labels.append(DNSRecord.readable(label))
            }
        }
    }
}

public enum DNSAnswer: Hashable, Sendable {
    case records([DNSRecord])
    case noRecords
    case noSuchName
    case timedOut
    case notAllowed
    case failed(Int32)
}
