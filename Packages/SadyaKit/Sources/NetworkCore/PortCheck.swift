import Foundation
import Network

public enum PortState: Hashable, Sendable {
    /// Something accepted the connection.
    case open
    /// The device answered that nothing is listening.
    case closed
    /// Nothing came back. A firewall or an absent device look the same.
    case noAnswer
    case unreachable
    case notAllowed
}

public enum PortCheck {
    /// Opens a TCP connection and closes it at once. No data is sent.
    public static func check(_ address: IPAddress, port: UInt16, timeout: Duration = .seconds(3)) async -> PortState {
        guard address.isSingleDevice, let port = NWEndpoint.Port(rawValue: port), port != .any else { return .unreachable }
        let parameters = NWParameters.tcp
        // A proxy would answer for itself, not for the device.
        parameters.preferNoProxies = true
        let connection = NWConnection(host: .init(address.description), port: port, using: parameters)
        let states = AsyncStream<PortState> { continuation in
            let queue = DispatchQueue(label: "sadya.port")
            connection.stateUpdateHandler = { [weak connection] state in
                let denied = connection?.currentPath?.unsatisfiedReason == .localNetworkDenied
                guard let result = Self.result(of: state, denied: denied) else { return }
                continuation.yield(result)
                continuation.finish()
            }
            continuation.onTermination = { _ in connection.cancel() }
            connection.start(queue: queue)
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            queue.asyncAfter(deadline: .now() + seconds) { continuation.yield(.noAnswer); continuation.finish() }
        }
        for await state in states { return state }
        return .noAnswer
    }

    static func result(of state: NWConnection.State, denied: Bool) -> PortState? {
        switch state {
        case .ready: .open
        case .waiting(let error), .failed(let error):
            if denied { .notAllowed } else { result(of: error) }
        default: nil
        }
    }

    private static func result(of error: NWError) -> PortState {
        guard case .posix(let code) = error else { return .unreachable }
        return switch code {
        case .ECONNREFUSED, .ECONNRESET: .closed
        case .ETIMEDOUT: .noAnswer
        default: .unreachable
        }
    }

    /// What usually listens on a port. A convention, not a finding.
    public static func usualUse(of port: UInt16) -> String? {
        [21: "FTP", 22: "SSH", 23: "Telnet", 25: "Mail (SMTP)", 53: "DNS", 80: "Web (HTTP)", 110: "Mail (POP3)",
         143: "Mail (IMAP)", 443: "Web (HTTPS)", 445: "File sharing (SMB)", 548: "File sharing (AFP)", 587: "Mail (submission)",
         631: "Printing (IPP)", 993: "Mail (IMAP, secure)", 1883: "MQTT", 3000: "Development server", 3306: "MySQL",
         3389: "Remote Desktop", 5000: "AirPlay or development server", 5173: "Vite", 5432: "PostgreSQL", 5900: "Screen sharing (VNC)", 6379: "Redis",
         8080: "Web (alternate)", 8443: "Web (alternate, secure)", 9100: "Printing (raw)", 27017: "MongoDB"][port]
    }
}
