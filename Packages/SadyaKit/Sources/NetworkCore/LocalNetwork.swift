import Foundation

/// A network this device is attached to directly, such as its Wi-Fi.
public struct LocalNetwork: Hashable, Sendable, Identifiable {
    public let interface: String
    /// This device's own address on the network.
    public let address: IPAddress
    public let prefixLength: Int

    public init(interface: String, address: IPAddress, prefixLength: Int) {
        self.interface = interface
        self.address = address
        self.prefixLength = prefixLength
    }

    public var id: String { "\(interface) \(address)" }

    /// The most addresses one scan covers.
    public static let scanLimit = 1024

    public func contains(_ other: IPAddress) -> Bool {
        guard other.bytes.count == address.bytes.count else { return false }
        for bit in 0..<prefixLength {
            let mask = UInt8(0x80) >> (bit % 8)
            if other.bytes[bit / 8] & mask != address.bytes[bit / 8] & mask { return false }
        }
        return true
    }

    /// The range a scan covers: the whole network, or the part around this
    /// device when the network is larger than `scanLimit`.
    public var scanPrefix: Int { max(prefixLength, 22) }
    public var isScanPartial: Bool { scanPrefix != prefixLength }

    public var scanRange: String { "\(IPAddress(number: address.number & scanMask))/\(scanPrefix)" }

    private var scanMask: UInt32 { scanPrefix == 0 ? 0 : ~UInt32(0) << (32 - UInt32(scanPrefix)) }

    /// Every address to try, without this device, the network address and the
    /// broadcast address. IPv4 only, because an IPv6 network is far too large.
    public var scanAddresses: [IPAddress] {
        guard address.isIPv4 else { return [] }
        let first = address.number & scanMask, last = first | ~scanMask
        let wholeFirst = address.number & networkMask, wholeLast = wholeFirst | ~networkMask
        return (first...last).compactMap { number in
            // A /31 or /32 has no network or broadcast address.
            if prefixLength < 31, number == wholeFirst || number == wholeLast { return nil }
            return number == address.number ? nil : IPAddress(number: number)
        }
    }

    private var networkMask: UInt32 { prefixLength == 0 ? 0 : ~UInt32(0) << (32 - UInt32(prefixLength)) }

    /// The networks in use now, without loopback, mobile data and VPNs.
    public static func attached() -> [LocalNetwork] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [LocalNetwork] = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let item = entry?.pointee, let raw = item.ifa_addr, let mask = item.ifa_netmask else { continue }
            let flags = Int32(bitPattern: item.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_BROADCAST != 0,
                  flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  let address = IPAddress(raw) else { continue }
            // The mask's family can be left out, so read it as the address's.
            let offset = address.isIPv4 ? 4 : 8
            let length = Int(mask.pointee.sa_len)
            let maskBytes = UnsafeRawBufferPointer(start: mask, count: length).dropFirst(offset).prefix(address.bytes.count)
            let prefix = maskBytes.reduce(0) { $0 + $1.nonzeroBitCount }
            found.append(LocalNetwork(interface: String(cString: item.ifa_name), address: address, prefixLength: prefix))
        }
        return found
    }

    /// Networks a scan can cover, the likeliest first.
    public static func scannable() -> [LocalNetwork] {
        attached()
            .filter { $0.address.isIPv4 && !$0.address.isLinkLocal && $0.prefixLength > 0 }
            .sorted { ($0.interface.hasPrefix("en") ? 0 : 1, $0.interface) < ($1.interface.hasPrefix("en") ? 0 : 1, $1.interface) }
    }
}
