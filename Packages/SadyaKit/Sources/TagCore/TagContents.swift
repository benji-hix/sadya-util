import Foundation

/// A tag as it was just read.
public struct TagContents: Hashable, Sendable {
    public enum Meaning: Hashable, Sendable {
        case blank
        /// Holds something this phone can't make sense of, such as a write cut short.
        case unreadable
        case note(TagNote)
        /// Written by a later version of the app.
        case newer
        /// Someone else's data, one line for each record.
        case foreign([String])
    }

    public var records: [TagRecord]
    /// The most bytes the tag can hold.
    public var capacity: Int
    public var isWritable: Bool
    public var isUnreadable: Bool

    public init(records: [TagRecord], capacity: Int, isWritable: Bool, isUnreadable: Bool = false) {
        self.records = records; self.capacity = capacity; self.isWritable = isWritable; self.isUnreadable = isUnreadable
    }

    public var meaning: Meaning {
        if isUnreadable { return .unreadable }
        if records.isBlank { return .blank }
        switch records.lazy.compactMap(TagNote.decode).first {
        case .note(let note): return .note(note)
        case .newer: return .newer
        case .damaged, nil: return .foreign(records.map(\.summary))
        }
    }

    /// What sits beside our note, one line for each record. Our own text copy doesn't count.
    public var others: [String] {
        switch meaning { case .note, .newer: break; default: return [] }
        guard let ours = records.firstIndex(where: { TagNote.decode($0) != nil }) else { return [] }
        return records.enumerated().compactMap { index, record in
            if index == ours || record.format == 0 { return nil }
            if index == ours + 1, case .note(let note) = meaning, note.isTextCopy(record) { return nil }
            return record.summary
        }
    }

    /// Unreadable tags all look the same here, so the app says so when it asks.
    func holdsTheSame(as other: TagContents) -> Bool {
        records == other.records && isUnreadable == other.isUnreadable
    }
}

public enum TagWrite {
    public enum Decision: Equatable, Sendable {
        case write([TagRecord])
        case readOnly
        case tooSmall(needed: Int, capacity: Int)
        /// It holds something the person hasn't agreed to replace.
        case askFirst
    }

    /// Whether `note` may go on the tag now in front of the phone. `replacing`
    /// is what the person agreed to replace, so swapping in a different tag asks again.
    public static func decide(_ note: TagNote, on tag: TagContents, replacing agreed: TagContents?) -> Decision {
        guard tag.isWritable else { return .readOnly }
        guard let records = note.records(fitting: tag.capacity) else {
            return .tooSmall(needed: note.smallestSize, capacity: tag.capacity)
        }
        let isBlank = tag.records.isBlank && !tag.isUnreadable
        guard isBlank || tag.records == records || agreed.map(tag.holdsTheSame) == true else { return .askFirst }
        return .write(records)
    }
}
