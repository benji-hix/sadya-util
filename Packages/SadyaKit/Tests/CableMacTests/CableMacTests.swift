#if os(macOS)
import CableCore
import Foundation
import Testing
@testable import CableMac

private func port(_ number: Int, _ active: [String]?, type: String = "USB-C") -> Properties {
    var p: Properties = ["PortTypeDescription": .string(type), "PortNumber": .int(number), "PortDescription": .string("Port-\(type)@\(number)"),
                         "BuiltIn": .bool(true), "ConnectionActive": .bool(active != nil)]
    p["TransportsActive"] = .array((active ?? []).map { .string($0) })
    return p
}
private func detail(_ number: Int, _ extra: Properties, type: String = "USB-C") -> Properties {
    ["ParentBuiltInPortNumber": .int(number), "ParentBuiltInPortTypeDescription": .string(type)].merging(extra) { $1 }
}
private func phone(on number: Int?, _ bps: Int = 480_000_000, location: Int = 0x03100000) -> Properties {
    var d: Properties = ["USB Product Name": .string("iPhone"), "idVendor": .int(0x05AC), "UsbLinkSpeed": .int(bps), "locationID": .int(location)]
    if let number { d["UsbIOPort"] = .string("Port-USB-C@\(number)") }
    return d
}
private func power(_ number: Int, type: String = "USB-C", mA: Int = 4700) -> Properties {
    detail(number, ["PowerSourceName": .string("USB-PD"),
                    "WinningPowerSourceOption": .dictionary(["Voltage (mV)": .int(20000), "Max Current (mA)": .int(mA)])], type: type)
}
private let adapter: Properties = ["Name": .string("96W USB-C Power Adapter"), "AdapterVoltage": .int(20000), "Current": .int(4700)]
private func vdos(_ words: [UInt32]) -> PropertyValue {
    .dictionary(["VDOs": .array(words.map { w in .data(withUnsafeBytes(of: w.littleEndian) { Data($0) }) })])
}
private let cable240W40G: [UInt32] = [3 << 27 | 0x05AC, 0, 0, 0b011 | 0b10 << 5 | 0b11 << 9 | 1 << 17]

@Suite struct PortTests {
    /// Trimmed from a real dump: charger on 2, iPhone at USB 2.0 speed on 4.
    @Test func realDump() throws {
        let json = """
        {"adapter":{"AdapterVoltage":20000,"Current":4700,"Name":"96W USB-C Power Adapter"},
         "cableChips":[{"Metadata":{},"ParentBuiltInPortNumber":2,"ParentBuiltInPortTypeDescription":"USB-C"}],
         "devices":[{"Device Speed":2,"USB Product Name":"iPhone","USBSpeed":3,"UsbIOPort":"Port-USB-C@4","UsbLinkSpeed":480000000,"idVendor":1452,"locationID":51380224}],
         "ports":[
          {"BuiltIn":true,"ConnectionActive":true,"PortDescription":"Port-USB-C@4","PortNumber":4,"PortTypeDescription":"USB-C","TransportsActive":["CC","USB2"]},
          {"BuiltIn":true,"ConnectionActive":false,"PortDescription":"Port-USB-C@1","PortNumber":1,"PortTypeDescription":"USB-C","TransportsActive":[]},
          {"BuiltIn":true,"ConnectionActive":true,"PortDescription":"Port-USB-C@2","PortNumber":2,"PortTypeDescription":"USB-C","TransportsActive":["CC"]},
          {"BuiltIn":true,"ConnectionActive":false,"PortDescription":"Port-MagSafe 3@1","PortNumber":1,"PortTypeDescription":"MagSafe 3","TransportsActive":[]},
          {"BuiltIn":true,"ConnectionActive":false,"PortDescription":"Port-HDMI@3","PortNumber":3,"PortTypeDescription":"HDMI","TransportsActive":[]}],
         "powerSources":[{"ParentBuiltInPortNumber":2,"ParentBuiltInPortTypeDescription":"USB-C","PowerSourceName":"USB-PD","WinningPowerSourceOption":{"Max Current (mA)":4700,"Voltage (mV)":20000}},
          {"ParentBuiltInPortNumber":2,"ParentBuiltInPortTypeDescription":"USB-C","PowerSourceName":"Brick ID"}],
         "thunderboltLinks":[],"usb3Links":[]}
        """
        let s = PortParser.snapshots(try JSONDecoder().decode(RegistryProperties.self, from: Data(json.utf8)))
        #expect(s.map(\.portNumber) == [1, 2, 4] && s.map(\.connected) == [false, true, true])
        #expect(s[1].marker == .presentButUnread && s[1].device == nil)
        #expect(s[1].charger == .init(name: "96W USB-C Power Adapter", volts: 20, amps: 4.7))
        #expect(s[2].charger == nil && s[2].marker == .notReported)
        #expect(s[2].device == .init(name: "iPhone", linkBitsPerSecond: 480e6, deviceLimitBitsPerSecond: nil))
    }
    @Test func idlePortIgnoresLeftovers() {
        var idle = port(1, nil)
        idle["TransportsActive"] = .array([.string("USB3")])
        idle["SOPMfgString"] = .string("iPhone")
        let all = RegistryProperties(ports: [idle], cableChips: [detail(1, ["Metadata": vdos(cable240W40G)])],
                                     usb3Links: [detail(1, ["SuperSpeedSignaling": .int(2)])], powerSources: [power(1)], adapter: adapter, devices: [phone(on: 1)])
        #expect(PortParser.snapshots(all) == [PortSnapshot(portNumber: 1, connected: false)])
    }
    @Test func readableMarker() {
        let all = RegistryProperties(ports: [port(1, ["CC"])], cableChips: [detail(1, ["Metadata": vdos(cable240W40G)])])
        guard case .read(let m) = PortParser.snapshots(all)[0].marker else { Issue.record("marker not read"); return }
        #expect(m.speed == .gen3 && m.maxWatts == 240 && m.vendorID == 0x05AC)
    }
    @Test func detailsFromMagSafeWithTheSameNumberAreIgnored() {
        let all = RegistryProperties(ports: [port(1, ["CC"])], cableChips: [detail(1, ["Metadata": vdos(cable240W40G)], type: "MagSafe 3")])
        #expect(PortParser.snapshots(all)[0].marker == .notReported)
    }
    @Test func usb3Gen2Phone() {
        let all = RegistryProperties(ports: [port(4, ["CC", "USB2", "USB3"])],
                                     usb3Links: [detail(4, ["Active": .bool(true), "Tunneled": .bool(false), "SuperSpeedSignaling": .int(2)])],
                                     devices: [phone(on: 4, 10_000_000_000)])
        let s = PortParser.snapshots(all, phoneModel: "iPhone19,4")[0]
        #expect(s.usb3Generation == 2 && s.device == .init(name: "iPhone", linkBitsPerSecond: 10e9, deviceLimitBitsPerSecond: 10e9))
    }
    @Test func tunneledAndInactiveUSB3AreIgnored() {
        let gen2: Properties = ["SuperSpeedSignaling": .int(2)]
        let all = RegistryProperties(ports: [port(1, ["CC", "USB3"]), port(2, ["CC", "USB2"])],
                                     usb3Links: [detail(1, gen2.merging(["Tunneled": .bool(true)]) { $1 }), detail(1, gen2.merging(["Active": .bool(false)]) { $1 }), detail(2, gen2)])
        #expect(PortParser.snapshots(all).allSatisfy { $0.usb3Generation == nil })
    }
    @Test(arguments: [(0, nil), (2, 20), (3, 40), (4, 80), (9, nil)] as [(Int, Int?)])
    func thunderboltSpeeds(code: Int, gbps: Int?) {
        let all = RegistryProperties(ports: [port(1, ["CC", "CIO"])], thunderboltLinks: [detail(1, ["CableSpeed": .int(code)])])
        #expect(PortParser.snapshots(all)[0].thunderboltGbps == gbps)
    }
    /// macOS writes "No" for some number keys. "Yes" must not become 1.
    @Test func malformedValues() {
        var odd = port(1, ["CC", "USB3", "Carrier pigeon"])
        odd["TransportsActive"] = .array([.string("USB3"), .string("Carrier pigeon"), .int(3)])
        let short = PropertyValue.dictionary(["VDOs": .array([.data(Data([1, 2])), .string("x")])])
        var badAdapter = adapter; badAdapter["AdapterVoltage"] = .bool(true)
        let all = RegistryProperties(ports: [odd, ["PortTypeDescription": .string("USB-C"), "PortNumber": .string("2")], [:]],
                                     cableChips: [detail(1, ["Metadata": short])], usb3Links: [detail(1, ["SuperSpeedSignaling": .bool(true)])],
                                     powerSources: [power(1)], adapter: badAdapter, devices: [["UsbIOPort": .string("Port-USB-C@1"), "UsbLinkSpeed": .int(-1)]])
        let s = PortParser.snapshots(all)
        #expect(s.count == 1 && s[0].active == [.usb3] && s[0].usb3Generation == nil)
        #expect(s[0].marker == .presentButUnread && s[0].charger == nil)
        #expect(s[0].device == .init(name: "USB device", linkBitsPerSecond: nil, deviceLimitBitsPerSecond: nil))
    }
}

@Suite struct ChargerTests {
    private func charger(_ sources: [Properties]) -> PortSnapshot.Charger? {
        PortParser.snapshots(.init(ports: [port(1, ["CC"])], powerSources: sources, adapter: adapter))[0].charger
    }
    @Test func onlyACertainSourceCounts() {
        #expect(charger([power(1)])?.amps == 4.7)
        #expect(charger([]) == nil)
        #expect(charger([power(1), power(2)]) == nil)
        #expect(charger([power(1, type: "MagSafe 3")]) == nil)
        #expect(charger([power(1), power(1, type: "MagSafe 3")]) == nil)
        #expect(charger([power(1, mA: 3000)]) == nil)
        var other = power(1, type: "MagSafe 3"); other["PowerSourceName"] = .string("Something else")
        #expect(charger([power(1), other]) == nil)
    }
}

@Suite struct DeviceTests {
    private let usb2 = ["CC", "USB2"]
    @Test(arguments: [("iPhone19,4", 10e9), ("iPhone17,3", 480e6), ("iPhone99,1", nil), (nil, nil)] as [(String?, Double?)])
    func usb2PhoneLimitNeedsAKnownModel(model: String?, limit: Double?) {
        let d = PortParser.snapshots(.init(ports: [port(4, usb2)], devices: [phone(on: 4)]), phoneModel: model)[0].device
        #expect(d == .init(name: "iPhone", linkBitsPerSecond: 480e6, deviceLimitBitsPerSecond: limit))
    }
    @Test func limitIsForiPhonesOnly() {
        var other = phone(on: 4); other["USB Product Name"] = .string("Chosen name"); other["idVendor"] = .int(1)
        let d = PortParser.snapshots(.init(ports: [port(4, usb2)], devices: [other]), phoneModel: "iPhone19,4")[0].device
        #expect(d?.name == "USB device" && d?.deviceLimitBitsPerSecond == nil)
    }
    @Test func twoPhonesGetNoLimit() {
        let s = PortParser.snapshots(.init(ports: [port(1, usb2), port(4, usb2)], devices: [phone(on: 1), phone(on: 4)]), phoneModel: "iPhone19,4")
        #expect(s.allSatisfy { $0.device?.name == "iPhone" && $0.device?.deviceLimitBitsPerSecond == nil })
    }
    @Test func deviceBehindAHubIsNotAttached() {
        let hub: Properties = ["UsbIOPort": .string("Port-USB-C@1"), "UsbLinkSpeed": .int(5_000_000_000)]
        let s = PortParser.snapshots(.init(ports: [port(1, usb2)], devices: [phone(on: nil, location: 0x01110000), hub]))
        #expect(s[0].device == .init(name: "USB device", linkBitsPerSecond: 5e9, deviceLimitBitsPerSecond: nil))
    }
    /// For Macs that publish no link between USB sockets and ports.
    @Test func withoutLinksOnlyASingleAnswerCounts() {
        func devices(_ ports: [Properties], _ devices: [Properties]) -> [PortSnapshot.Device?] { PortParser.snapshots(.init(ports: ports, devices: devices)).map(\.device) }
        #expect(devices([port(1, usb2), port(2, ["CC"])], [phone(on: nil)])[0]?.name == "iPhone")
        #expect(devices([port(1, usb2), port(2, usb2)], [phone(on: nil)]) == [nil, nil])
        #expect(devices([port(1, usb2)], [phone(on: nil), phone(on: nil, location: 0x01100000)]) == [nil])
        #expect(devices([port(1, usb2)], [phone(on: nil, location: 0x01110000)]) == [nil])
        #expect(devices([port(1, usb2), port(2, ["CC", "CIO"])], [phone(on: nil)]) == [nil, nil])
    }
    @Test func speedCodesDiffer() {
        #expect(PortParser.linkSpeed(["Device Speed": .int(3)]) == 5e9)
        #expect(PortParser.linkSpeed(["USBSpeed": .int(3)]) == 480e6)
        #expect(PortParser.linkSpeed(["Device Speed": .int(42)]) == nil)
    }
}

@Suite struct PrivacyTests {
    @Test func onlyAllowedKeysSurvive() {
        let raw: Properties = ["PortNumber": .int(1), "ConnectionUUID": .string("secret"),
                               "Metadata": .dictionary(["VDOs": .array([]), "Serial Number": .string("secret")]), "Other": .dictionary(["a": .int(1)])]
        #expect(RegistryProperties.filtered(raw, ["PortNumber", "Metadata", "Other"]) ==
                ["PortNumber": .int(1), "Metadata": .dictionary(["VDOs": .array([])]), "Other": .dictionary([:])])
    }
    @Test func bytesSurviveTheDump() throws {
        let value: Properties = ["VDOs": .array([.data(Data([0xAC, 5, 0, 0x1B]))]), "Yes": .bool(true), "One": .int(1)]
        #expect(try JSONDecoder().decode(Properties.self, from: JSONEncoder().encode(value)) == value)
    }
    @Test func yesIsNotOne() {
        #expect(PropertyValue(kCFBooleanTrue) == .bool(true) && PropertyValue(1 as CFNumber) == .int(1) && PropertyValue(1.5 as CFNumber) == nil)
    }
}
#endif
