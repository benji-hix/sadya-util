#if DEBUG
import Foundation
import NetworkCore
import NetworkDiscovery

/// Sample data for screenshots: `-network devices|ping|dns|ports|blocked`.
/// Every address is from a range reserved for documentation.
@MainActor
enum NetworkSample {
    static let name = UserDefaults.standard.string(forKey: "network")
    static var isOn: Bool { name != nil }

    static func model() -> NetworkToolkitModel {
        let model = NetworkToolkitModel(sources: sources(blocked: name == "blocked"))
        let tool = name.flatMap(NetworkTool.init) ?? .devices
        model.tool = tool
        model.host = tool == .dns ? "example.com" : "192.0.2.20"
        model.start(tool)
        return model
    }

    nonisolated static func ip(_ text: String) -> IPAddress { IPAddress(text)! }

    nonisolated static let devices = [
        NetworkDevice(address: ip("192.0.2.1"), hostName: "router.example", pingTime: .microseconds(2400)),
        NetworkDevice(address: ip("192.0.2.10"), isThisDevice: true),
        NetworkDevice(address: ip("192.0.2.20"), hostName: "office-printer.local",
                      services: [.init(type: "_ipp._tcp", name: "Office Printer"), .init(type: "_http._tcp", name: "Office Printer")], pingTime: .milliseconds(14)),
        NetworkDevice(address: ip("192.0.2.31"), pingTime: .milliseconds(41)),
    ]

    nonisolated static func sources(blocked: Bool) -> NetworkSources {
        NetworkSources(
            networks: { [LocalNetwork(interface: "en0", address: ip("192.0.2.10"), prefixLength: 24)] },
            needsPermission: { _ in blocked },
            waitForPermission: { show in if blocked { await show(); try? await Task.sleep(for: .seconds(3600)) } },
            addresses: { _ in [ip("192.0.2.20")] },
            pinger: { _ in { .microseconds(Int.random(in: 9_000...16_000)) } },
            port: { _, port in port == 22 ? .closed : port == 80 ? .open : .noAnswer },
            lookup: { name, type in
                switch type {
                case .a: .records([DNSRecord(name: name, type: .a, timeToLive: 300, value: "192.0.2.80")])
                case .aaaa: .records([DNSRecord(name: name, type: .aaaa, timeToLive: 300, value: "2001:db8::80")])
                case .mx: .records([DNSRecord(name: name, type: .mx, timeToLive: 3600, value: "10 mail.example.com")])
                default: .noRecords
                }
            },
            scan: { _ in AsyncStream { $0.yield(.init(devices: devices, progress: 1)); $0.finish() } },
            pause: {}
        )
    }
}
#endif
