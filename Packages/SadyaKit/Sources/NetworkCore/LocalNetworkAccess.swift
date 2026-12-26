import Foundation
import Network

/// Apple's Local Network permission. There is no way to read it directly, so
/// this opens a UDP connection to a neighbouring address, which sends nothing
/// but makes the system ask, or say that access is off.
public enum LocalNetworkAccess {
    /// True when reaching `address` needs the permission.
    public static func isNeeded(for address: IPAddress, on networks: [LocalNetwork] = LocalNetwork.attached()) -> Bool {
        if address.isLoopback || networks.contains(where: { $0.address.bytes == address.bytes }) { return false }
        return address.isLinkLocal || networks.contains { $0.contains(address) }
    }

    /// Returns once access is allowed. Calls `blocked` while the system is
    /// asking or access is off, and carries on by itself when that changes.
    public static func wait(blocked: @Sendable () async -> Void) async {
        guard let network = LocalNetwork.scannable().first, let neighbour = network.scanAddresses.first else { return }
        for await state in probe(neighbour) {
            guard state == .blocked else { return }
            await blocked()
        }
    }

    private enum Probe { case blocked, settled }

    private static func probe(_ address: IPAddress) -> AsyncStream<Probe> {
        AsyncStream { continuation in
            let queue = DispatchQueue(label: "sadya.local-network")
            // Port 9 is "discard". Nothing is sent to it.
            let connection = NWConnection(host: .init(address.description), port: 9, using: .udp)
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .waiting where connection?.currentPath?.unsatisfiedReason == .localNetworkDenied:
                    continuation.yield(.blocked)
                    queue.asyncAfter(deadline: .now() + 2) { [weak connection] in connection?.restart() }
                case .ready, .waiting, .failed:
                    continuation.yield(.settled)
                    continuation.finish()
                default: break
                }
            }
            continuation.onTermination = { _ in connection.cancel() }
            connection.start(queue: queue)
        }
    }
}
