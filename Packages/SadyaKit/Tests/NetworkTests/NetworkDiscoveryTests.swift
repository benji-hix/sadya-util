import Foundation
import Testing
@testable import NetworkCore
@testable import NetworkDiscovery

struct NetworkDiscoveryTests {
    let printer = IPAddress("192.0.2.20")!

    @Test func reportsAboutOneAddressBecomeOneDevice() {
        var list = DeviceList()
        list.add(.answered(printer, .milliseconds(9)))
        list.add(.answered(printer, .milliseconds(4)))
        list.add(.dnsName(printer, "printer.example."))
        #expect(list.devices.first?.name == "printer.example")
        // Bonjour comes from the device itself, so it replaces a DNS name.
        list.add(.service(.init(type: "_ipp._tcp", name: "Office Printer"), host: "office-printer.local.", printer))
        list.add(.dnsName(printer, "other.example."))
        #expect(list.devices == [NetworkDevice(address: printer, hostName: "office-printer.local",
                                               services: [.init(type: "_ipp._tcp", name: "Office Printer")], pingTime: .milliseconds(4))])
        #expect(list.devices.first?.name == "Office Printer")
    }

    @Test func devicesAreInAddressOrder() {
        var list = DeviceList()
        for text in ["192.0.2.100", "192.0.2.9", "192.0.2.20"] { list.add(.answered(IPAddress(text)!, .zero)) }
        #expect(list.devices.map(\.address.description) == ["192.0.2.9", "192.0.2.20", "192.0.2.100"])
    }

    /// iOS silently finds nothing for a type that is missing from the list.
    @Test func theAppDeclaresEveryBonjourType() throws {
        let plist = URL(filePath: #filePath).appending(path: "../../../../../Config/Info.plist").standardized
        let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        #expect((values?["NSBonjourServices"] as? [String])?.sorted() == BonjourTypes.all)
        #expect((values?["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false)
    }
}
