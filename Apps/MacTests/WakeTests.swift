import Foundation
import Testing
import WakeCore

@MainActor struct WakeStoreTests {
    private let file = JSONFile<[WakeComputer]>(url: URL.temporaryDirectory.appending(path: "wake-\(UUID().uuidString)/computers.json"))
    private let computer = WakeComputer(name: "Desk PC", mac: MACAddress("00:00:5E:00:53:01")!, address: IPv4Address("192.0.2.7"))

    @Test func savesEditsAndDeletes() {
        let store = WakeStore(file: file)
        #expect(store.save(computer))
        var edited = computer
        edited.name = "Lab PC"
        #expect(store.save(edited))
        #expect(WakeStore(file: file).computers == [edited])
        #expect(store.delete(computer.id))
        #expect(WakeStore(file: file).computers.isEmpty)
    }

    @Test func keepsAnUnreadableFile() throws {
        let folder = file.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file.url)
        let store = WakeStore(file: file)
        #expect(store.loadProblem != nil)
        #expect(store.save(computer))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func failedSaveChangesNothing() throws {
        // A file where the folder should be makes every save fail.
        let blocker = URL.temporaryDirectory.appending(path: "wake-\(UUID().uuidString)")
        try Data().write(to: blocker)
        let store = WakeStore(file: JSONFile(url: blocker.appending(path: "computers.json")))
        #expect(!store.save(computer))
        #expect(store.computers.isEmpty)
        #expect(store.saveProblem != nil)
        // Once saving works again, the old message goes away.
        try FileManager.default.removeItem(at: blocker)
        #expect(store.save(computer))
        #expect(store.saveProblem == nil)
    }
}

struct WakeTextTests {
    private func text(_ broadcast: SendOutcome?, _ direct: SendOutcome?, nearby: Bool? = nil, on device: WakeText.Device = .iPhone) -> WakeText {
        WakeText(WakeReport(broadcast: broadcast, direct: direct, isAddressNearby: nearby), on: device)
    }

    @Test func goodOnlyWhenItCanArrive() {
        #expect(text(.sent, nil).isGood)
        #expect(text(.sent, .failed(65)).isGood)
        #expect(text(.failed(13), .sent).isGood)
        #expect(text(.sent, .sent, nearby: true).isGood)
        #expect(!text(.sent, .sent, nearby: false).isGood)
        #expect(!text(.failed(13), .sent, nearby: false).isGood)
        #expect(!text(nil, .sent, nearby: false).isGood)
        #expect(!text(nil, nil).isGood)
        #expect(!text(.failed(13), nil).isGood)
        #expect(!text(.failed(13), .failed(65)).isGood)
    }

    @Test func namesTheRightFix() {
        #expect(text(.failed(13), nil).message.contains("IP address"))
        #expect(!text(.failed(65), nil, on: .mac).message.contains("approval"))
        #expect(text(.failed(65), nil, on: .mac).message.contains("System Settings"))
        #expect(text(nil, nil).message.contains("Join the same network"))
    }
}
