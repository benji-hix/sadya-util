import NetworkCore

/// A device seen on the local network. Each fact is nil until something
/// reported it, so nil means "not known", never "none".
///
/// There is no hardware (MAC) address: iOS has no way for an app to read other
/// devices' addresses, and macOS 27 returns an empty list to apps, also when
/// they run the `arp` command.
public struct NetworkDevice: Identifiable, Hashable, Sendable {
    public struct Service: Hashable, Sendable, Comparable {
        /// The Bonjour type, such as `_ssh._tcp`.
        public let type: String
        public let name: String

        public init(type: String, name: String) { self.type = type; self.name = name }

        public var title: String { BonjourTypes.titles[type] ?? type }
        public static func < (a: Self, b: Self) -> Bool { (a.title, a.name) < (b.title, b.name) }
    }

    /// The IPv4 address, which is also what identifies the device in a scan.
    public let address: IPAddress
    /// A name from Bonjour or, failing that, from the network's DNS server.
    public internal(set) var hostName: String?
    public internal(set) var services: Set<Service> = []
    /// How long a ping took. Nil when the device didn't answer one.
    public internal(set) var pingTime: Duration?
    public internal(set) var isThisDevice = false

    public var id: IPAddress { address }

    public init(address: IPAddress, hostName: String? = nil, services: Set<Service> = [],
                pingTime: Duration? = nil, isThisDevice: Bool = false) {
        self.address = address; self.hostName = hostName
        self.services = services; self.pingTime = pingTime; self.isThisDevice = isThisDevice
    }

    /// The friendliest name known.
    public var name: String? {
        for type in BonjourTypes.namedAfterDevice {
            if let name = services.filter({ $0.type == type }).map(\.name).min() { return name }
        }
        guard let hostName else { return nil }
        return hostName.hasSuffix(".local") ? String(hostName.dropLast(6)) : hostName
    }
}

/// Gathers what each source reports into one entry per address.
struct DeviceList {
    enum Finding: Sendable {
        case thisDevice(IPAddress)
        case answered(IPAddress, Duration)
        case service(NetworkDevice.Service, host: String, IPAddress)
        case dnsName(IPAddress, String)
    }

    private var found: [IPAddress: NetworkDevice] = [:]

    var devices: [NetworkDevice] { found.values.sorted { $0.address < $1.address } }
    func contains(_ address: IPAddress) -> Bool { found[address] != nil }

    mutating func add(_ finding: Finding) {
        switch finding {
        case .thisDevice(let address): update(address) { $0.isThisDevice = true }
        case .answered(let address, let time): update(address) { $0.pingTime = min(time, $0.pingTime ?? time) }
        case .service(let service, let host, let address):
            update(address) { $0.services.insert(service); $0.hostName = Self.tidy(host) }
        case .dnsName(let address, let name): update(address) { if $0.hostName == nil { $0.hostName = Self.tidy(name) } }
        }
    }

    private mutating func update(_ address: IPAddress, _ change: (inout NetworkDevice) -> Void) {
        change(&found[address, default: NetworkDevice(address: address)])
    }

    private static func tidy(_ name: String) -> String {
        let name = DNSRecord.readable(name.utf8)
        return name.hasSuffix(".") ? String(name.dropLast()) : name
    }
}
