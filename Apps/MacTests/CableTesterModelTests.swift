import CableCore
import CableTransport
import Foundation
import Testing

private func phonePort(_ number: Int, named: Bool = true) -> PortSnapshot {
    var port = PortSnapshot(portNumber: number, connected: true)
    port.active = [.cc, .usb2, .usb3]
    port.usb3Generation = 2
    if named { port.device = .init(name: "iPhone", linkBitsPerSecond: 10e9, deviceLimitBitsPerSecond: 10e9) }
    return port
}
private func charger(_ number: Int) -> PortSnapshot {
    var port = PortSnapshot(portNumber: number, connected: true)
    port.active = [.cc]
    port.charger = .init(name: nil, volts: 20, amps: 3)
    return port
}

/// A pretend Mac and phone whose connections change on demand.
private actor Bench {
    var ports: [PortSnapshot]
    var phones: [USBPhone]
    var shared: [Wire.Library] = []
    var measureCount = 0
    var hold = false
    init(ports: [PortSnapshot], phones: [Int]) { self.ports = ports; self.phones = phones.map(USBPhone.init) }
    func set(ports: [PortSnapshot], phones: [Int]) { self.ports = ports; self.phones = phones.map(USBPhone.init) }
    func setHold(_ value: Bool) { hold = value }
    func share(_ library: Wire.Library) { shared.append(library) }
    func measure() async throws -> SpeedMeasurement {
        measureCount += 1
        while hold { try await Task.sleep(for: .milliseconds(5)) }
        return SpeedMeasurement(toPhoneBitsPerSecond: 3e9, fromPhoneBitsPerSecond: 4e9)
    }

    nonisolated var sources: CableSources {
        CableSources(
            snapshots: { _ in await self.ports },
            phones: { try Task.checkCancellation(); return await self.phones },
            hello: { _ in Wire.Hello(model: "iPhone0,0") },
            measure: { _, progress in progress(0.5); return try await self.measure() },
            share: { library, _ in await self.share(library) })
    }
}

@MainActor private func ready(_ bench: Bench) async throws -> CableTesterModel {
    let model = CableTesterModel(sources: bench.sources, store: CableStore(sample: []))
    await model.refresh()
    model.updateLink()
    try await wait { isReady(model) }
    return model
}
@MainActor private func isReady(_ model: CableTesterModel) -> Bool {
    if case .ready = model.phoneStatus { true } else { false }
}
@MainActor private func wait(_ condition: () -> Bool) async throws {
    for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    try #require(condition())
}
@MainActor private func hasSpeed(_ model: CableTesterModel) -> Bool {
    model.assessment.findings.contains { $0.kind == .measuredSpeed }
}

@Suite struct PhonePortTests {
    @Test func onlyACertainMatchCounts() {
        #expect(PhonePort.find(in: [charger(1), phonePort(2)]) == .port(2))
        #expect(PhonePort.find(in: [phonePort(1, named: false)]) == .unclear)
        #expect(PhonePort.find(in: [phonePort(1), phonePort(2)]) == .unclear)
        #expect(PhonePort.find(in: [charger(1)]) == .unclear)
    }
}

@MainActor @Suite struct CableTesterModelTests {
    @Test func resultStaysOnlyWithItsAttachment() async throws {
        let bench = Bench(ports: [phonePort(1)], phones: [7])
        let model = try await ready(bench)
        #expect(model.canTest)
        model.startTest()
        try await wait { !model.isTesting }
        #expect(hasSpeed(model))
        // Something else plugged in elsewhere doesn't matter.
        await bench.set(ports: [phonePort(1), charger(2)], phones: [7])
        await model.refresh()
        #expect(hasSpeed(model))
        // A replug between two reads: same port, new number for the phone.
        await bench.set(ports: [phonePort(1)], phones: [8])
        await model.refresh()
        #expect(!hasSpeed(model))
    }

    @Test func unpluggingDropsTheResult() async throws {
        let bench = Bench(ports: [phonePort(1)], phones: [7])
        let model = try await ready(bench)
        model.startTest()
        try await wait { !model.isTesting }
        #expect(hasSpeed(model))
        await bench.set(ports: [], phones: [])
        await model.refresh()
        #expect(model.assessment.headline == "Nothing detected")
        await bench.set(ports: [phonePort(1)], phones: [])
        await model.refresh()
        #expect(!hasSpeed(model))
    }

    @Test func swapDuringTestGivesNoResult() async throws {
        let bench = Bench(ports: [phonePort(1)], phones: [7])
        let model = try await ready(bench)
        await bench.setHold(true)
        model.startTest()
        await bench.set(ports: [phonePort(1)], phones: [8])
        await bench.setHold(false)
        try await wait { !model.isTesting }
        #expect(!hasSpeed(model))
        #expect(model.message?.contains("changed") == true)
    }

    @Test func cancelStopsAndKeepsThePhone() async throws {
        let bench = Bench(ports: [phonePort(1)], phones: [7])
        let model = try await ready(bench)
        await bench.setHold(true)
        model.startTest()
        model.cancelTest()
        try await wait { !model.isTesting }
        #expect(!hasSpeed(model))
        #expect(model.message == "Test stopped.")
        #expect(model.canTest)
    }

    @Test func severalPhonesOrUnclearPortsBlockTheTest() async throws {
        let bench = Bench(ports: [phonePort(1), phonePort(2)], phones: [7, 8])
        let model = CableTesterModel(sources: bench.sources, store: CableStore(sample: []))
        await model.refresh()
        #expect(model.phoneStatus == .several && !model.canTest)
        model.startTest()
        #expect(!model.isTesting)
        await bench.set(ports: [phonePort(1, named: false)], phones: [7])
        await model.refresh()
        model.updateLink()
        try await wait { isReady(model) }
        #expect(!model.canTest && model.testHint.contains("isn't clear"))
        #expect(await bench.measureCount == 0)
    }

    @Test func sharesOnlyWhenSomethingChanged() async throws {
        let bench = Bench(ports: [phonePort(1)], phones: [7])
        let model = try await ready(bench)
        for _ in 0..<5 {
            await model.refresh()
            model.updateLink()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await bench.shared.count == 1)
        model.store.add(model.assessment, name: "Test")
        model.updateLink()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await bench.shared.last?.records.count == 1)
    }

    @Test func bigLibrariesAreTrimmedNewestFirst() throws {
        let assessment = CableAssessment(port: phonePort(1))
        let records = (0..<2000).map { CableRecord(name: "\($0)", testedAt: Date(timeIntervalSince1970: Double($0)), assessment: assessment) }
        let fitted = CableTesterModel.fitting(.init(current: assessment, records: records))
        #expect(try JSONEncoder().encode(fitted).count <= Wire.maxPayload)
        #expect(fitted.records.first?.name == "1999" && fitted.records.count > 50)
    }
}

@MainActor @Suite struct CableStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "sadya-tests-\(UUID().uuidString)")
    private var file: JSONFile<[CableRecord]> { JSONFile(url: folder.appending(path: "cables.json")) }

    @Test func saveRenameDeleteSurviveReload() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CableStore(file: file)
        #expect(store.problem == nil)
        store.add(CableAssessment(port: phonePort(1)), name: "  Black Anker, 1 m ")
        let id = try #require(CableStore(file: file).records.first).id
        store.rename(id, to: "Desk")
        #expect(CableStore(file: file).records.first?.name == "Desk")
        store.delete(id)
        #expect(CableStore(file: file).records.isEmpty)
    }

    @Test func badFileIsMovedAsideNotDeleted() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: file.url)
        let store = CableStore(file: file)
        #expect(store.records.isEmpty && store.problem != nil)
        store.add(CableAssessment(port: phonePort(1)), name: "New")
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("unreadable") }
        #expect(kept.count == 1)
        #expect(try Data(contentsOf: folder.appending(path: kept[0])) == Data("{not json".utf8))
        #expect(CableStore(file: file).records.count == 1)
    }

    @Test func unopenableFileIsNeverOverwritten() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder in the file's place can't be read as data.
        try FileManager.default.createDirectory(at: file.url, withIntermediateDirectories: true)
        let store = CableStore(file: file)
        #expect(!store.add(CableAssessment(port: phonePort(1)), name: "New"))
        #expect(store.records.isEmpty && store.problem != nil)
    }
}
