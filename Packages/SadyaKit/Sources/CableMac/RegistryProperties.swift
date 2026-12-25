#if os(macOS)
import Foundation
import IOKit

/// Everything the parser looks at, copied out of the I/O Registry.
struct RegistryProperties: Codable, Sendable {
    var ports: [Properties] = []
    var cableChips: [Properties] = []
    var usb3Links: [Properties] = []
    var thunderboltLinks: [Properties] = []
    var powerSources: [Properties] = []
    var adapter: Properties?
    var devices: [Properties] = []

    /// The only keys ever kept. Serial numbers, UUIDs and names people give
    /// their devices must stay off this list, because the dump is shared.
    enum Keys {
        static let parent = ["ParentBuiltInPortNumber", "ParentPortNumber", "ParentBuiltInPortTypeDescription", "ParentPortTypeDescription"]
        static let port = ["PortTypeDescription", "PortNumber", "PortDescription", "BuiltIn", "ConnectionActive", "TransportsActive"]
        static let cableChip = parent + ["Metadata"]
        static let usb3 = parent + ["Active", "Tunneled", "SuperSpeedSignaling"]
        static let thunderbolt = parent + ["Active", "CableSpeed"]
        static let power = parent + ["PowerSourceName", "WinningPowerSourceOption"]
        static let device = ["USB Product Name", "idVendor", "locationID", "UsbLinkSpeed", "Device Speed", "USBSpeed"]
        /// What to keep inside dictionaries. A dictionary not listed here is emptied.
        static let nested: [String: Set<String>] = [
            "Metadata": ["VDOs"],
            "WinningPowerSourceOption": ["Voltage (mV)", "Max Current (mA)"],
            "AdapterDetails": ["Name", "AdapterVoltage", "Current"],
        ]
    }

    /// Keeps allowed keys only, including inside nested dictionaries.
    static func filtered(_ raw: Properties, _ keys: [String]) -> Properties {
        raw.filter { keys.contains($0.key) }.reduce(into: [:]) { kept, item in
            if let inner = item.value.dictionary {
                let allowed = Keys.nested[item.key] ?? []
                kept[item.key] = .dictionary(inner.filter { allowed.contains($0.key) })
            } else { kept[item.key] = item.value }
        }
    }

    /// Reads properties only. Never opens a driver and never sets a value.
    static func read() -> RegistryProperties {
        var all = RegistryProperties()
        // Every kind of port is an IOPort; the parser keeps the USB-C ones.
        all.ports = nodes("IOPort") { properties($0, Keys.port) }.filter { $0["PortTypeDescription"] != nil }
        all.cableChips = nodes("IOPortTransportComponentCCUSBPDSOPp") { properties($0, Keys.cableChip) }
        all.usb3Links = nodes("IOPortTransportStateUSB3") { properties($0, Keys.usb3) }
        all.thunderboltLinks = nodes("IOPortTransportStateCIO") { properties($0, Keys.thunderbolt) }
        all.powerSources = nodes("IOPortFeaturePowerSource") { properties($0, Keys.power) }
        all.adapter = nodes("AppleSmartBattery") { properties($0, ["AdapterDetails"]) }.first?["AdapterDetails"]?.dictionary
        all.devices = nodes("IOUSBHostDevice", device)
        return all
    }

    /// A device plus the port its USB socket names, such as "Port-USB-C@4".
    /// Only the direct parent counts: behind a hub it names nothing.
    private static func device(_ service: io_service_t) -> Properties {
        var kept = properties(service, Keys.device)
        // Product names can be personal on some devices, so keep only Apple's plain ones.
        if let name = kept["USB Product Name"]?.string {
            kept["USB Product Name"] = .string(PortParser.genericName(name))
        }
        var parent: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS {
            defer { IOObjectRelease(parent) }
            if let path = property(parent, "UsbIOPort")?.string, let port = path.split(separator: "/").last {
                kept["UsbIOPort"] = .string(String(port))
            }
        }
        return kept
    }

    private static func nodes(_ name: String, _ read: (io_service_t) -> Properties) -> [Properties] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Properties] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            found.append(read(service))
        }
        return found
    }

    private static func properties(_ entry: io_registry_entry_t, _ keys: [String]) -> Properties {
        var raw: Properties = [:]
        for key in keys { raw[key] = property(entry, key) }
        return filtered(raw, keys)
    }

    /// One key at a time: cheaper than copying whole nodes, and private values
    /// next to the wanted ones are never fetched.
    private static func property(_ entry: io_registry_entry_t, _ key: String) -> PropertyValue? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0).flatMap { PropertyValue($0.takeRetainedValue()) }
    }
}
#endif
