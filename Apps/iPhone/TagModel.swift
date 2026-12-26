import CableCore
import Foundation
import Observation
import TagCore

@MainActor @Observable
final class TagModel {
    /// A write that stopped because the tag wasn't empty.
    struct Pending: Equatable { var note: TagNote; var found: TagContents }

    private(set) var contents: TagContents?
    private(set) var isBusy = false
    private(set) var problem: String?
    /// True just after a write, until the next scan.
    private(set) var justWritten = false
    var pending: Pending?
    private let reader: any TagReading

    init(reader: any TagReading = TagModel.defaultReader) {
        self.reader = reader
        #if DEBUG
        // `-demo` with `-tag cable|device|foreign|blank|locked|newer|mixed|broken` opens on a tag already read.
        if let sample = reader as? SampleTagReader { contents = sample.shown }
        #endif
    }

    var isAvailable: Bool { reader.isAvailable }

    func clearProblem() { problem = nil }

    func scan() async {
        await run {
            let read = try await self.reader.read()
            self.contents = read
            self.justWritten = false
        }
    }

    /// Returns true once the tag holds the note.
    @discardableResult
    func write(_ note: TagNote, replacing agreed: TagContents? = nil) async -> Bool {
        var done = false
        await run {
            switch try await self.reader.write(note, replacing: agreed) {
            case .written(let now): self.contents = now; self.justWritten = true; done = true
            case .needsAgreement(let found): self.pending = Pending(note: note, found: found)
            }
        }
        return done
    }

    private func run(_ work: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do { try await work() } catch let error as TagProblem {
            // What was shown may not be the tag in hand any more.
            if error != .cancelled { problem = error.message; contents = nil; justWritten = false }
        } catch { problem = TagProblem.lostContact(whileWriting: false).message; contents = nil; justWritten = false }
    }

    private static var defaultReader: any TagReading {
        #if DEBUG
        if Sample.isOn { return SampleTagReader() }
        #endif
        return NFCTagReader()
    }
}

#if DEBUG
/// A pretend tag for the simulator, which has no NFC.
struct SampleTagReader: TagReading {
    static let name = UserDefaults.standard.string(forKey: "tag")
    var isAvailable: Bool { Self.name != "none" }

    var shown: TagContents? { Self.name == nil || Self.name == "none" ? nil : tag }

    private var tag: TagContents {
        let link = TagRecord(format: 1, type: Data("U".utf8), payload: Data([4]) + Data("example.com/menu".utf8))
        let newer = TagRecord(format: 4, type: Data("com.benjihix:tag".utf8), payload: Data([99]))
        let device = TagNote(kind: .device, name: "Hall router", details: "Firmware checked in June. Reset button is under the label.")
        let records: [TagRecord] = switch Self.name {
        case "cable", "locked": Sample.records.first.map { TagNote($0).records(includingText: true) } ?? []
        case "device": device.records(includingText: true)
        case "foreign": [link]
        case "newer": [newer]
        case "mixed": device.records(includingText: true) + [link]
        default: []
        }
        return TagContents(records: records, capacity: 492, isWritable: Self.name != "locked", isUnreadable: Self.name == "broken")
    }

    func read() async throws -> TagContents { tag }

    func write(_ note: TagNote, replacing agreed: TagContents?) async throws -> TagWriteResult {
        switch TagWrite.decide(note, on: tag, replacing: agreed) {
        case .write(let records): .written(TagContents(records: records, capacity: 492, isWritable: true))
        case .askFirst: .needsAgreement(tag)
        case .readOnly: throw TagProblem.readOnly
        case .tooSmall(let needed, let capacity): throw TagProblem.tooSmall(needed: needed, capacity: capacity)
        }
    }
}
#endif
