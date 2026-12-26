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
    /// UDP can lose packets, so a broadcast that works goes out this many times.
    var tries = 4
    /// Used while nothing gets out, which leaves time to answer the Local Network question.
    var patientTries = 12
    /// Accepted packets to the IP address before believing them. The system
    /// takes a few seconds to notice that nothing answers there.
    var addressTries = 7
    var pause: Duration = .seconds(1)
    /// Nothing goes out later than this, even if iOS paused the app meanwhile.
    var timeLimit: Duration = .seconds(30)

    public init() {}

    public func wake(_ mac: MACAddress, at address: IPv4Address?) async throws -> WakeReport {
        let clock = ContinuousClock()
        let end = clock.now + timeLimit
        var broadcast, direct: SendOutcome?
        var isNearby = address.map { _ in false }
        var goodBroadcasts = 0, accepted = 0

        for attempt in 0..<(max(tries, patientTries) + addressTries) {
            if attempt > 0 {
                try await Task.sleep(for: pause)
                guard clock.now < end else { break }
            }
            if goodBroadcasts >= tries || accepted >= addressTries { break }
            // Nothing got out: waiting helps only if an answer may still come.
            if accepted == 0, attempt >= patientTries { break }
            if attempt >= tries, direct == .failed(EHOSTDOWN) || (broadcast == nil && direct == nil) { break }

            let networks = networks()
            let homes = networks.filter { network in address.map(network.contains) ?? false }
            if !homes.isEmpty, isNearby == false {
                // Earlier packets went to other networks, so they don't count.
                isNearby = true
                (broadcast, direct) = (nil, nil)
                (goodBroadcasts, accepted) = (0, 0)
            }

            let results = networks.map { (network: $0, outcome: send(mac.magicPacket, $0.broadcast, $0.interface)) }
            // If we know which network the computer is on, only that one counts.
            let relevant = results.filter { isNearby == true ? homes.contains($0.network) : !$0.network.isBridge }.map(\.outcome)
            if relevant.contains(.sent) {
                broadcast = .sent
                goodBroadcasts += 1
            } else if broadcast != .sent, let failure = relevant.first {
                broadcast = failure
            }

            // Leaves by the computer's own network, so cellular or a VPN can't take it.
            if let address, !homes.isEmpty || isNearby == false {
                let outcomes = (homes.isEmpty ? [0] : homes.map(\.interface)).map { send(mac.magicPacket, address, $0) }
                if outcomes.contains(.sent) { accepted += 1 }
                // After "host down" the system accepts packets again while it
                // looks once more, so that error stands.
                if direct != .failed(EHOSTDOWN) {
                    if outcomes.contains(.sent) {
                        direct = .sent
                    } else if direct != .sent || outcomes.contains(.failed(EHOSTDOWN)) {
                        direct = outcomes.contains(.failed(EHOSTDOWN)) ? .failed(EHOSTDOWN) : outcomes.first
                    }
                }
            }
        }
        return WakeReport(broadcast: broadcast, direct: direct, isAddressNearby: isNearby)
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
