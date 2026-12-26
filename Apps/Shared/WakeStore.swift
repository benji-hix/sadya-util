import Foundation
import Observation
import WakeCore

/// Saved computers, kept in one small file on this device.
@MainActor @Observable
final class WakeStore {
    /// One list for the app, read when the tool first opens.
    static let shared = WakeStore()

    private(set) var computers: [WakeComputer] = []
    /// Set when the saved list couldn't be read; stays until dismissed.
    var loadProblem: String?
    /// About the latest change only.
    private(set) var saveProblem: String?
    private let file: JSONFile<[WakeComputer]>
    private var canSave = true

    init(file: JSONFile<[WakeComputer]> = JSONFile(url: AppFiles.url("computers.json"))) {
        self.file = file
        switch file.load() {
        case .missing: break
        case .value(let saved): computers = saved
        case .movedAside(let name):
            loadProblem = "Your saved computers couldn't be read. The old file was kept as \"\(name)\", and a new list was started."
        case .blocked:
            canSave = false
            loadProblem = "Your saved computers couldn't be opened. The file was left alone, so changes can't be saved. Reopen the app to try again."
        }
    }

    func clearSaveProblem() { saveProblem = nil }

    /// Adds the computer, or replaces the one with the same id.
    @discardableResult
    func save(_ computer: WakeComputer) -> Bool {
        change { computers in
            if let index = computers.firstIndex(where: { $0.id == computer.id }) {
                computers[index] = computer
            } else {
                computers.append(computer)
            }
        }
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool { change { $0.removeAll { $0.id == id } } }

    /// The list changes only if the file did.
    private func change(_ edit: (inout [WakeComputer]) -> Void) -> Bool {
        var next = computers
        edit(&next)
        guard canSave else {
            saveProblem = "This change wasn't saved, because the saved computers file couldn't be opened. Reopen the app to try again."
            return false
        }
        do {
            try file.save(next)
            computers = next
            saveProblem = nil
            return true
        } catch {
            saveProblem = "This change couldn't be saved. Check that this device has free space, then try again."
            return false
        }
    }
}
