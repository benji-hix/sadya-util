import Foundation

/// The IPv4 address of one computer.
public struct IPv4Address: Hashable, Sendable, CustomStringConvertible {
    /// In the order people write it: 192.0.2.1 is 0xC0000201.
    let value: UInt32

    init(value: UInt32) { self.value = value }

    /// Refuses addresses that don't belong to a single other computer.
    public init?(_ text: String) {
        var raw = in_addr()
        guard inet_pton(AF_INET, text.trimmingCharacters(in: .whitespacesAndNewlines), &raw) == 1 else { return nil }
        value = UInt32(bigEndian: raw.s_addr)
        let first = value >> 24
        guard first != 0, first != 127, first < 224 else { return nil }
    }

    public var description: String {
        [24, 16, 8, 0].map { String((value >> UInt32($0)) & 0xFF) }.joined(separator: ".")
    }
}

extension IPv4Address: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let address = IPv4Address(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a computer's IPv4 address")
        }
        self = address
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A network this device is joined to right now.
struct JoinedNetwork: Equatable, Sendable {
    let interface: UInt32
    let address: IPv4Address
    let mask: UInt32
    /// Virtual machines and Internet Sharing use bridges, and nothing says
    /// which. Packets go there too, but success there alone proves little.
    var isBridge = false

    var broadcast: IPv4Address { IPv4Address(value: address.value | ~mask) }
    func contains(_ other: IPv4Address) -> Bool { other.value & mask == address.value & mask }

    /// Leaves out cellular, VPN, and self-assigned 169.254 addresses, which
    /// mean there is no real network.
    static func current() -> [JoinedNetwork] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let entry = entry?.pointee, let address = ipv4(entry.ifa_addr), let mask = ipv4(entry.ifa_netmask) else { return nil }
            let flags = Int32(bitPattern: entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_BROADCAST != 0, flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  mask != 0, mask != .max, address >> 16 != 0xA9FE else { return nil }
            let name = String(cString: entry.ifa_name)
            return JoinedNetwork(interface: if_nametoindex(entry.ifa_name), address: IPv4Address(value: address), mask: mask,
                                 isBridge: ["bridge", "vmnet"].contains(where: name.hasPrefix))
        }
    }

    private static func ipv4(_ pointer: UnsafeMutablePointer<sockaddr>?) -> UInt32? {
        guard let pointer, pointer.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
        return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }
}
