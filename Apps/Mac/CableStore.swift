import CableCore
import Foundation
import Observation

/// Saved cables, kept in one small file on this Mac.
@MainActor @Observable
final class CableStore {
    private(set) var records: [CableRecord] = []
    var problem: String?
    private let file: JSONFile<[CableRecord]>?
    private var canSave = true

    init(file: JSONFile<[CableRecord]> = JSONFile(url: AppFiles.url("cables.json"))) {
        self.file = file
        switch file.load() {
        case .missing: break
        case .value(let saved): records = saved
        case .movedAside(let name):
            problem = "Your saved cables couldn't be read. The old file was kept as \"\(name)\", and a new list was started."
        case .blocked:
            canSave = false
            problem = "Your saved cables couldn't be opened. The file was left alone, so new cables can't be saved. Reopen the app to try again."
        }
    }

    init(sample: [CableRecord]) { file = nil; records = sample }

    @discardableResult
    func add(_ assessment: CableAssessment, name: String) -> Bool {
        change { $0.insert(CableRecord(name: Self.clean(name), assessment: assessment), at: 0) }
    }
    func rename(_ id: UUID, to name: String) {
        change { records in
            if let index = records.firstIndex(where: { $0.id == id }) { records[index].name = Self.clean(name) }
        }
    }
    func delete(_ id: UUID) { change { $0.removeAll { $0.id == id } } }

    static func clean(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unnamed cable" : String(trimmed.prefix(100))
    }

    /// The list changes only if the file did.
    @discardableResult
    private func change(_ edit: (inout [CableRecord]) -> Void) -> Bool {
        var next = records
        edit(&next)
        guard canSave else {
            problem = "This change wasn't saved, because the saved cables file couldn't be opened. Reopen the app to try again."
            return false
        }
        do {
            try file?.save(next)
            records = next
            return true
        } catch {
            problem = "This change couldn't be saved. Check that the Mac has free space, then try again."
            return false
        }
    }
}
