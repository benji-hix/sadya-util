import NetworkCore
import NetworkDiscovery
import Testing
@testable import NetworkUI

@MainActor
struct NetworkToolkitModelTests {
    func model(_ change: (inout NetworkSources) -> Void = { _ in }) -> NetworkToolkitModel {
        var sources = NetworkSample.sources(blocked: false)
        change(&sources)
        let model = NetworkToolkitModel(sources: sources)
        model.host = "192.0.2.20"
        return model
    }

    @Test func pingCountsAnswers() async {
        let model = model()
        model.start(.ping)
        await model.finish()
        #expect(model.attempts.count == NetworkToolkitModel.pingCount)
        #expect(model.running == nil && model.problems.isEmpty && model.pingTarget == "192.0.2.20")
    }

    @Test func aNameShowsTheAddressUsed() async {
        let model = model()
        model.host = "printer.example"
        model.start(.ports)
        await model.finish()
        #expect(model.portTarget == "printer.example (192.0.2.20)")
        #expect(model.portResults.map(\.state) == [.closed, .open, .noAnswer])
    }

    @Test(arguments: [NetworkTool.ping, .dns, .ports])
    func badHostsAreExplained(tool: NetworkTool) async {
        let model = model()
        model.host = "not a host"
        model.start(tool)
        await model.finish()
        #expect(model.problems[tool] != nil && model.running == nil)
        #expect(model.attempts.isEmpty && model.dnsResults.isEmpty && model.portResults.isEmpty)
    }

    @Test func broadcastIsRefusedBeforeAnythingIsSent() async {
        let model = model {
            $0.addresses = { _ in [IPAddress("255.255.255.255")!] }
            $0.pinger = { _ in Issue.record("pinged a broadcast address"); return { nil } }
        }
        model.start(.ping)
        await model.finish()
        #expect(model.problems[.ping] != nil)
    }

    @Test func anAddressIsLookedUpBackwards() async {
        let model = model { $0.lookup = { name, type in .records([DNSRecord(name: name, type: type, timeToLive: 1, value: name)]) } }
        model.start(.dns)
        await model.finish()
        #expect(model.dnsResults.map(\.type) == [.ptr])
        guard case .records(let records) = model.dnsResults.first?.answer else { Issue.record("no records"); return }
        #expect(records.first?.value == "20.2.0.192.in-addr.arpa.")
    }

    @Test func waitsForPermissionAndStops() async {
        let model = NetworkToolkitModel(sources: NetworkSample.sources(blocked: true))
        model.start(.devices)
        while !model.isWaitingForPermission { await Task.yield() }
        #expect(model.scan == nil)
        model.stop()
        #expect(!model.isWaitingForPermission && model.running == nil)
    }

    @Test func aScanFillsTheList() async {
        let model = model()
        model.start(.devices)
        await model.finish()
        #expect(model.scan?.devices.count == 4 && model.didFinishScan)
    }

    @Test func aScanFollowsANetworkThatChangedSinceOpening() async {
        nonisolated(unsafe) var current: [LocalNetwork] = []
        let model = model { $0.networks = { current } }
        #expect(model.network == nil)
        for address in ["192.0.2.10", "198.51.100.10"] {
            current = [LocalNetwork(interface: "en0", address: IPAddress(address)!, prefixLength: 24)]
            model.start(.devices)
            await model.finish()
            #expect(model.network?.address.description == address)
            #expect(model.didFinishScan && model.scan != nil)
        }
    }

    @Test func noNetworkIsExplained() async {
        let model = model { $0.networks = { [] } }
        model.start(.devices)
        await model.finish()
        #expect(model.problems[.devices] != nil && model.scan == nil)
    }

    @Test func aStoppedRunCannotChangeTheNextOne() async {
        let model = model { $0.pause = { try? await Task.sleep(for: .milliseconds(20)) } }
        model.start(.ping)
        while model.attempts.isEmpty { await Task.yield() }
        model.tool = .dns
        #expect(model.running == nil)
        let count = model.attempts.count
        model.start(.dns)
        await model.finish()
        #expect(model.attempts.count == count && model.dnsResults.map(\.type) == [.ptr])
    }

    @Test func aRefusedPortCheckSaysWhy() async {
        let model = model { $0.port = { _, _ in .notAllowed } }
        model.start(.ports)
        await model.finish()
        #expect(model.problems[.ports] == NetworkToolkitModel.permissionText)
    }
}
