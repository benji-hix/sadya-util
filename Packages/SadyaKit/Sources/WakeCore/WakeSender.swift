import Foundation

/// What happened to one way of sending the packet.
public enum SendOutcome: Equatable, Sendable {
    /// Handed to the network. Nothing ever confirms that it arrived.
    case sent
    /// The system's error number.
    case failed(Int32)
}

public struct WakeReport: Equatable, Sendable {
    /// To every device on the joined networks; nil when there is no Wi-Fi or Ethernet.
    public let broadcast: SendOutcome?
    /// Straight to the saved IP address; nil when none is saved.
    public let direct: SendOutcome?
    /// Whether the saved IP address belongs to a joined network; nil when none is saved.
    public let isAddressNearby: Bool?

    public init(broadcast: SendOutcome?, direct: SendOutcome?, isAddressNearby: Bool?) {
        self.broadcast = broadcast
        self.direct = direct
        self.isAddressNearby = isAddressNearby
    }

    public var wasSent: Bool { broadcast == .sent || direct == .sent }
}

/// Sends Wake-on-LAN packets. It only sends: it never listens or looks for devices.
public struct WakeSender: Sendable {
    /// The usual port for this. Network adapters look at the contents, not the port.
    static let port: UInt16 = 9

    var networks: @Sendable () -> [JoinedNetwork] = { JoinedNetwork.current() }
    /// Packet, destination, interface to leave by (0 for any).
    var send: @Sendable ([UInt8], IPv4Address, UInt32) -> SendOutcome = { sendPacket($0, to: $1, port: port, interface: $2) }
    /// UDP can lose packets, so the packet always goes out a few times.
    var tries = 4
    /// Used until a broadcast gets through. It leaves time to answer the Local
    /// Network question, and for the system to report that nothing answers at
    /// the saved IP address, which takes it several seconds.
    var patientTries = 12
    var pause: Duration = .seconds(1)

    public init() {}

    /// One broadcast that got out is enough. For the IP address the last try
    /// decides, because the system accepts packets before it knows whether
    /// anything is there.
    public func wake(_ mac: MACAddress, at address: IPv4Address?) async throws -> WakeReport {
        var report = WakeReport(broadcast: nil, direct: nil, isAddressNearby: nil)
        for attempt in 0..<max(tries, patientTries) {
            // Without a network or an address, waiting longer can't help.
            if attempt >= tries, report.broadcast == .sent || (report.broadcast, report.direct) == (nil, nil) { break }
            if attempt > 0 { try await Task.sleep(for: pause) }
            let networks = networks()
            let broadcasts = networks.map { send(mac.magicPacket, $0.broadcast, $0.interface) }
            report = WakeReport(
                broadcast: report.broadcast == .sent || broadcasts.contains(.sent) ? .sent : broadcasts.first,
                direct: address.map { send(mac.magicPacket, $0, 0) },
                isAddressNearby: address.map { address in networks.contains { $0.contains(address) } }
            )
        }
        return report
    }
}

func sendPacket(_ packet: [UInt8], to address: IPv4Address, port: UInt16, interface: UInt32) -> SendOutcome {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { return .failed(errno) }
    defer { close(fd) }
    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    var on: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return .failed(errno) }
    if interface != 0 {
        var interface = interface
        guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &interface, socklen_t(MemoryLayout<UInt32>.size)) == 0 else { return .failed(errno) }
    }
    var to = sockaddr_in()
    to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    to.sin_family = sa_family_t(AF_INET)
    to.sin_port = port.bigEndian
    to.sin_addr.s_addr = address.value.bigEndian
    let count = withUnsafePointer(to: &to) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    if count == packet.count { return .sent }
    return .failed(count < 0 ? errno : EMSGSIZE)
}
