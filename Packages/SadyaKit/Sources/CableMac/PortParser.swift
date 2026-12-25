#if os(macOS)
import CableCore
import Foundation

/// Turns copied registry properties into snapshots. No I/O Registry access, so
/// tests can drive it. Anything missing or odd becomes nil.
enum PortParser {
    static func snapshots(_ all: RegistryProperties, phoneModel: String? = nil) -> [PortSnapshot] {
        var seen: Set<Int> = []
        let ports = all.ports.filter {
            guard $0["PortTypeDescription"]?.string == "USB-C", $0["BuiltIn"]?.bool != false,
                  let number = $0["PortNumber"]?.int else { return false }
            return seen.insert(number).inserted
        }
        var result = ports.map { snapshot($0, all) }
        attachCharger(all, to: &result)
        attachDevices(all, ports: ports, phoneModel: phoneModel, to: &result)
        return result.sorted { $0.portNumber < $1.portNumber }
    }

    private static func snapshot(_ port: Properties, _ all: RegistryProperties) -> PortSnapshot {
        let number = port["PortNumber"]?.int ?? 0
        // Idle ports keep values from the last thing plugged in.
        guard port["ConnectionActive"]?.bool == true else { return PortSnapshot(portNumber: number, connected: false) }
        var s = PortSnapshot(portNumber: number, connected: true)
        s.active = Set((port["TransportsActive"]?.array ?? []).compactMap { $0.string.flatMap(PortSnapshot.Transport.init) })
        if s.active.contains(.usb3) {
            // Tunneled links belong to a dock at the far end, not to this cable.
            s.usb3Generation = only(all.usb3Links.filter { usbCPort($0) == number && $0["Active"]?.bool != false && $0["Tunneled"]?.bool != true }
                .compactMap { $0["SuperSpeedSignaling"]?.int }.filter { $0 == 1 || $0 == 2 })
        }
        if s.active.contains(.cio) {
            s.thunderboltGbps = only(all.thunderboltLinks.filter { usbCPort($0) == number && $0["Active"]?.bool != false }
                .compactMap { $0["CableSpeed"]?.int }.compactMap { [2: 20, 3: 40, 4: 80][$0] })
        }
        let chips = all.cableChips.filter { usbCPort($0) == number }
        if let marker = chips.lazy.compactMap(marker).first { s.marker = .read(marker) }
        else if !chips.isEmpty { s.marker = .presentButUnread }
        return s
    }

    /// The value, if all sources agree on one.
    private static func only(_ values: [Int]) -> Int? { Set(values).count == 1 ? values[0] : nil }

    /// Number of the USB-C port a detail node belongs to. MagSafe and USB-C
    /// ports share numbers, so the type must match too.
    private static func usbCPort(_ node: Properties) -> Int? {
        let type = node["ParentBuiltInPortTypeDescription"] ?? node["ParentPortTypeDescription"]
        guard type?.string == "USB-C" else { return nil }
        return node["ParentBuiltInPortNumber"]?.int ?? node["ParentPortNumber"]?.int
    }

    private static func marker(_ chip: Properties) -> CableMarker? {
        guard let raw = chip["Metadata"]?.dictionary?["VDOs"]?.array else { return nil }
        let vdos = raw.compactMap { value -> UInt32? in
            guard let bytes = value.data, bytes.count == 4 else { return nil }
            return bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        return vdos.count == raw.count ? CableMarker(vdos: vdos) : nil
    }

    /// The battery describes the charger but not its port. The port's power
    /// source says which port won, so use it only when both agree.
    private static func attachCharger(_ all: RegistryProperties, to result: inout [PortSnapshot]) {
        let winners = all.powerSources.filter { $0["WinningPowerSourceOption"]?.dictionary?.isEmpty == false }
        guard winners.count == 1, winners[0]["PowerSourceName"]?.string == "USB-PD", let number = usbCPort(winners[0]), let option = winners[0]["WinningPowerSourceOption"]?.dictionary,
              let i = result.firstIndex(where: { $0.portNumber == number && $0.connected }),
              let mV = all.adapter?["AdapterVoltage"]?.int, let mA = all.adapter?["Current"]?.int, mV > 0, mA > 0,
              option["Voltage (mV)"]?.int == mV, option["Max Current (mA)"]?.int == mA else { return }
        result[i].charger = .init(name: all.adapter?["Name"]?.string, volts: Double(mV) / 1000, amps: Double(mA) / 1000)
    }

    private static func attachDevices(_ all: RegistryProperties, ports: [Properties], phoneModel: String?, to result: inout [PortSnapshot]) {
        // A model describes one phone, so with two attached we can't say which.
        let limit = all.devices.filter(isPhone).count == 1 ? phoneModel.flatMap { PhoneModels.usbLimits[$0] } : nil
        func hasUSB(_ s: PortSnapshot) -> Bool { !s.active.isDisjoint(with: [.usb2, .usb3]) }
        func attach(_ devices: [Properties], to i: Int) {
            // A hub shows up twice, once per USB generation. Both use this cable; keep the faster.
            guard let device = devices.max(by: { (linkSpeed($0) ?? 0) < (linkSpeed($1) ?? 0) }) else { return }
            result[i].device = .init(name: device["USB Product Name"]?.string.map(genericName) ?? "USB device",
                                     linkBitsPerSecond: linkSpeed(device), deviceLimitBitsPerSecond: isPhone(device) ? limit : nil)
        }
        if all.devices.contains(where: { $0["UsbIOPort"] != nil }) {
            for port in ports {
                guard let name = port["PortDescription"]?.string,
                      let i = result.firstIndex(where: { $0.portNumber == port["PortNumber"]?.int }), hasUSB(result[i]) else { continue }
                attach(all.devices.filter { $0["UsbIOPort"]?.string == name }, to: i)
            }
            return
        }
        // No links published: accept only the case with a single possible answer.
        // A Thunderbolt dock adds USB devices of its own, so it rules this out.
        let candidates = result.indices.filter { hasUSB(result[$0]) }
        let direct = all.devices.filter(isDirect)
        if candidates.count == 1, direct.count == 1, !result.contains(where: { $0.active.contains(.cio) }) { attach(direct, to: candidates[0]) }
    }

    /// A location id holds one hex digit per hop after the bus number.
    private static func isDirect(_ device: Properties) -> Bool {
        guard let id = device["locationID"]?.int else { return false }
        return id & 0xF00000 != 0 && id & 0xFFFFF == 0
    }

    private static func isPhone(_ device: Properties) -> Bool {
        device["idVendor"]?.int == 0x05AC && device["USB Product Name"]?.string == "iPhone"
    }

    /// Product names can hold a name someone chose, so only known plain ones pass.
    static func genericName(_ name: String) -> String {
        ["iPhone", "iPad", "iPod"].contains(name) ? name : "USB device"
    }

    /// Negotiated speed. The two number codes come from different Apple headers
    /// and don't line up.
    static func linkSpeed(_ device: Properties) -> Double? {
        if let bps = device["UsbLinkSpeed"]?.int, bps > 0 { return Double(bps) }
        if let code = device["Device Speed"]?.int { return [0: 1.5e6, 1: 12e6, 2: 480e6, 3: 5e9, 4: 10e9, 5: 20e9][code] }
        return device["USBSpeed"]?.int.flatMap { [1: 12e6, 2: 1.5e6, 3: 480e6, 4: 5e9, 5: 10e9, 6: 20e9][$0] }
    }
}
#endif
