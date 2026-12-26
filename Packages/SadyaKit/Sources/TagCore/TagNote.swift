import CableCore
import Foundation

/// What Sadya Util keeps on a tag. Short, because small tags hold about 140 bytes.
public struct TagNote: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case cable, device, other
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    /// The part of a saved test that fits on a tag.
    public struct Test: Hashable, Sendable {
        /// Matches the saved cable, so the phone can show the full result.
        public var cableID: UUID
        public var headline: String
        public var evidence: Evidence
        public var testedAt: Date

        public init(_ record: CableRecord) {
            self.init(cableID: record.id, headline: record.assessment.headline,
                      evidence: record.assessment.evidence, testedAt: record.testedAt)
        }

        init(cableID: UUID, headline: String, evidence: Evidence, testedAt: Date) {
            self.cableID = cableID; self.headline = headline; self.evidence = evidence
            // Tags keep whole seconds.
            self.testedAt = Date(timeIntervalSince1970: testedAt.timeIntervalSince1970.rounded(.down))
        }
    }

    public var kind: Kind
    public var name: String
    public var details: String
    public var test: Test?

    public init(kind: Kind, name: String, details: String = "", test: Test? = nil) {
        self.kind = kind
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        self.test = test
    }

    public init(_ record: CableRecord) {
        self.init(kind: .cable, name: record.name, test: Test(record))
    }

    // MARK: On the tag

    static let version: UInt8 = 1
    /// An NFC Forum external type.
    static let type = Data("com.benjihix:tag".utf8)

    // Numbers on tags already written. Don't reuse or renumber them.
    private static let kinds: [(Kind, UInt8)] = [(.cable, 1), (.device, 2), (.other, 3)]
    private static let evidences: [(Evidence, UInt8)] = [(.read, 1), (.measured, 2), (.inferred, 3), (.unknown, 4)]

    /// Version, kind, name and details. A test adds its evidence, time, cable
    /// ID and headline. Text is a two-byte length, then UTF-8.
    private var packed: Data {
        func text(_ string: String) -> Data {
            // Longer text than this fits on no tag, so it is refused by size.
            let bytes = Data(string.utf8), length = UInt16(clamping: bytes.count)
            return Data([UInt8(length >> 8), UInt8(length & 0xFF)]) + bytes
        }
        var data = Data([Self.version, Self.kinds.first { $0.0 == kind }?.1 ?? 0]) + text(name) + text(details)
        if let test {
            data.append(Self.evidences.first { $0.0 == test.evidence }?.1 ?? 0)
            let seconds = UInt32(clamping: Int64(test.testedAt.timeIntervalSince1970))
            data += withUnsafeBytes(of: seconds.bigEndian) { Data($0) }
            data += withUnsafeBytes(of: test.cableID.uuid) { Data($0) }
            data += text(test.headline)
        }
        return data
    }

    /// Our own record, then the same facts as text when `includingText`.
    public func records(includingText: Bool) -> [TagRecord] {
        let ours = TagRecord(format: 4, type: Self.type, payload: packed)
        return includingText ? [ours, .text(plainText())] : [ours]
    }

    /// The fullest version that fits, or nil if none does.
    public func records(fitting capacity: Int) -> [TagRecord]? {
        [true, false].lazy.map { records(includingText: $0) }.first { $0.size <= capacity }
    }

    public var smallestSize: Int { records(includingText: false).size }

    /// The date is this phone's local one, like the app's own screens.
    func plainText(in zone: TimeZone = .current) -> String {
        let day = Date.ISO8601FormatStyle(timeZone: zone).year().month().day()
        var lines = [name]
        if let test {
            lines.append("\(test.headline) (\(test.evidence.label.lowercased()), tested \(test.testedAt.formatted(day)))")
        }
        if !details.isEmpty { lines.append(details) }
        return lines.joined(separator: "\n")
    }

    /// Whether `record` is the text copy of this note, written in any time zone.
    func isTextCopy(_ record: TagRecord) -> Bool {
        [-12, 0, 14].contains { hours in
            TimeZone(secondsFromGMT: hours * 3600).map { record == .text(plainText(in: $0)) } == true
        }
    }

    enum Decoded: Equatable { case note(TagNote), newer, damaged }

    static func decode(_ record: TagRecord) -> Decoded? {
        guard record.format == 4, record.type == type else { return nil }
        var bytes = Array(record.payload)[...]
        func take(_ count: Int) -> [UInt8]? {
            guard bytes.count >= count else { return nil }
            defer { bytes = bytes.dropFirst(count) }
            return Array(bytes.prefix(count))
        }
        func text() -> String? {
            guard let length = take(2), let raw = take(Int(length[0]) << 8 | Int(length[1])) else { return nil }
            return String(bytes: raw, encoding: .utf8)
        }
        guard let version = take(1)?[0], version > 0 else { return .damaged }
        guard version <= Self.version else { return .newer }
        guard let kind = take(1)?[0], let name = text(), let details = text() else { return .damaged }
        var note = TagNote(kind: kinds.first { $0.1 == kind }?.0 ?? .other, name: name, details: details)
        if !bytes.isEmpty {
            guard let evidence = take(1)?[0], let time = take(4), let id = take(16), let headline = text() else { return .damaged }
            note.test = Test(
                cableID: id.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }, headline: headline,
                evidence: evidences.first { $0.1 == evidence }?.0 ?? .unknown,
                testedAt: Date(timeIntervalSince1970: TimeInterval(time.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })))
        }
        return .note(note)
    }
}
