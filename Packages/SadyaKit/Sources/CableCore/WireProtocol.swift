import Foundation

/// Mac <-> iPhone messages. The iPhone listens on loopback only; the Mac
/// reaches it through macOS's own USB service. Frame: 1 byte kind, 4 byte
/// big-endian payload length, payload.
///
/// Mac connects, sends `hello`; phone answers `hello`. Then any number of:
///  - `startReceive`(TestRequest): phone sends `data` frames until the time or
///    byte cap, then `done`(TestResult).
///  - `startSend`(TestRequest): Mac sends `data` frames, then an empty `done`;
///    phone replies `done`(TestResult) with what it received.
///  - `library`(Library): phone stores it and replies with an empty `done`.
/// Data payloads live in memory and are thrown away. Nothing is written to disk.
public enum Wire {
    public static let port: UInt16 = 47017
    public static let version = 1
    public static let maxPayload = 1 << 20
    public static let maxSeconds = 5.0
    public static let maxBytes = 8 << 30

    public enum Kind: UInt8, Sendable { case hello = 1, startReceive, startSend, data, done, library, failure }

    public struct Hello: Codable, Sendable, Equatable {
        public var app = "sadya-util"
        public var version = Wire.version
        /// Such as "iPhone19,4". No name or serial number.
        public var model: String
        public init(model: String) { self.model = model }
    }
    public struct TestRequest: Codable, Sendable, Equatable {
        public var seconds: Double
        public init(seconds: Double) { self.seconds = seconds }
        public var safeSeconds: Double { seconds.isFinite ? min(max(seconds, 0.1), Wire.maxSeconds) : 0.1 }
    }
    public struct TestResult: Codable, Sendable, Equatable {
        public var bytes: Int
        public var seconds: Double
        public init(bytes: Int, seconds: Double) { self.bytes = bytes; self.seconds = seconds }
        public var bitsPerSecond: Double { seconds > 0 ? Double(bytes) * 8 / seconds : 0 }
    }
    /// The Mac's live result and saved cables, for showing on the phone.
    public struct Library: Codable, Sendable, Equatable {
        public var current: CableAssessment?
        public var records: [CableRecord]
        public init(current: CableAssessment?, records: [CableRecord]) { self.current = current; self.records = records }
    }
    public enum WireError: Error, Equatable { case badHeader, tooLarge }

    public static func header(_ kind: Kind, length: Int) -> Data {
        var d = Data([kind.rawValue])
        withUnsafeBytes(of: UInt32(length).bigEndian) { d.append(contentsOf: $0) }
        return d
    }
    public static func parseHeader(_ d: Data) throws -> (kind: Kind, length: Int) {
        let b = [UInt8](d)
        guard b.count == 5, let kind = Kind(rawValue: b[0]) else { throw WireError.badHeader }
        let n = b[1...4].reduce(0) { $0 << 8 | Int($1) }
        guard n <= maxPayload else { throw WireError.tooLarge }
        return (kind, n)
    }
}
