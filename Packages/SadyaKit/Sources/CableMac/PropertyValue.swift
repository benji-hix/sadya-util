#if os(macOS)
import Foundation

/// One registry value. Yes/No and numbers stay separate, because macOS mixes
/// them up for some keys and a "Yes" must never read as 1.
enum PropertyValue: Hashable, Sendable {
    case bool(Bool), int(Int), string(String), data(Data)
    case array([PropertyValue]), dictionary([String: PropertyValue])

    var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    var int: Int? { if case .int(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var data: Data? { if case .data(let v) = self { v } else { nil } }
    var array: [PropertyValue]? { if case .array(let v) = self { v } else { nil } }
    var dictionary: Properties? { if case .dictionary(let v) = self { v } else { nil } }

    /// nil for kinds the reader never needs, such as decimals and dates.
    init?(_ raw: CFTypeRef) {
        switch CFGetTypeID(raw) {
        case CFBooleanGetTypeID(): self = .bool(raw as! Bool)
        case CFNumberGetTypeID():
            guard !CFNumberIsFloatType((raw as! CFNumber)), let n = raw as? Int else { return nil }
            self = .int(n)
        case CFStringGetTypeID(): self = .string(raw as! String)
        case CFDataGetTypeID(): self = .data(raw as! Data)
        case CFArrayGetTypeID(): self = .array((raw as! [AnyObject]).compactMap { PropertyValue($0) })
        case CFDictionaryGetTypeID():
            self = .dictionary((raw as? [String: AnyObject] ?? [:]).compactMapValues { PropertyValue($0) })
        default: return nil
        }
    }
}

typealias Properties = [String: PropertyValue]

/// JSON for the probe's dump and for test fixtures. Bytes become "hex:0011".
extension PropertyValue: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(String.self) {
            if v.hasPrefix("hex:") {
                let digits = Array(v.dropFirst(4))
                self = .data(Data(stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }))
            } else { self = .string(v) }
        }
        else if let v = try? c.decode([PropertyValue].self) { self = .array(v) }
        else { self = .dictionary(try c.decode(Properties.self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .data(let v): try c.encode("hex:" + v.map { String(format: "%02x", $0) }.joined())
        case .array(let v): try c.encode(v)
        case .dictionary(let v): try c.encode(v)
        }
    }
}
#endif
