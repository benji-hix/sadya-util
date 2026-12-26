import Foundation

/// A tag as it was just read.
public struct TagContents: Hashable, Sendable {
    public enum Meaning: Hashable, Sendable {
        case blank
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

    public init(records: [TagRecord], capacity: Int, isWritable: Bool) {
        self.records = records; self.capacity = capacity; self.isWritable = isWritable
    }

    public var meaning: Meaning {
        if records.isBlank { return .blank }
        switch records.lazy.compactMap(TagNote.decode).first {
        case .note(let note): return .note(note)
        case .newer: return .newer
        case .damaged, nil: return .foreign(records.map(\.summary))
        }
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
    public static func decide(_ note: TagNote, on tag: TagContents, replacing agreed: [TagRecord]?) -> Decision {
        guard tag.isWritable else { return .readOnly }
        guard let records = note.records(fitting: tag.capacity) else {
            return .tooSmall(needed: note.smallestSize, capacity: tag.capacity)
        }
        guard tag.records.isBlank || tag.records == agreed || tag.records == records else { return .askFirst }
        return .write(records)
    }
}
