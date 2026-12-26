import Foundation

/// The bytes of a ping. The payload carries a private marker, because every
/// program that pings sees every reply the device receives.
struct EchoPacket: Equatable {
    var marker: UInt64
    var sequence: UInt16

    static let payloadSize = 56

    func encoded(isIPv4: Bool) -> [UInt8] {
        var bytes: [UInt8] = [isIPv4 ? 8 : 128, 0, 0, 0]
        bytes += Self.big(UInt16(truncatingIfNeeded: marker)) + Self.big(sequence) + Self.big(marker)
        bytes += [UInt8](repeating: 0, count: Self.payloadSize - 8)
        // The system fills in the IPv6 checksum itself.
        if isIPv4 { bytes.replaceSubrange(2..<4, with: Self.big(Self.checksum(bytes))) }
        return bytes
    }

    /// Nil unless `bytes` is an echo reply. IPv4 replies can arrive with the
    /// IP header still in front, so both forms are read.
    static func reply(_ bytes: [UInt8], isIPv4: Bool) -> EchoPacket? {
        var start = 0
        if isIPv4, let first = bytes.first, first >> 4 == 4 {
            start = Int(first & 15) * 4
            guard start >= 20 else { return nil }
        }
        guard bytes.count >= start + 16, bytes[start] == (isIPv4 ? 0 : 129), bytes[start + 1] == 0 else { return nil }
        let marker = bytes[(start + 8)..<(start + 16)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return EchoPacket(marker: marker, sequence: UInt16(bytes[start + 6]) << 8 | UInt16(bytes[start + 7]))
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        for i in stride(from: 0, to: bytes.count, by: 2) {
            sum += UInt32(bytes[i]) << 8 | (i + 1 < bytes.count ? UInt32(bytes[i + 1]) : 0)
        }
        while sum > 0xFFFF { sum = sum >> 16 + sum & 0xFFFF }
        return ~UInt16(sum)
    }

    private static func big<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }
}

public struct SystemError: Error, Equatable, Sendable {
    public let code: Int32
    public init(code: Int32) { self.code = code }
}

/// Sends pings and matches the replies, using the ping socket Apple allows
/// without special rights. All state is used on `queue` only.
public final class EchoSocket: @unchecked Sendable {
    private let fd: Int32
    private let isIPv4: Bool
    private let marker = UInt64.random(in: .min ... .max)
    private let queue = DispatchQueue(label: "sadya.echo", qos: .userInitiated)
    private let source: DispatchSourceRead
    private var nextSequence: UInt16 = 0
    private var waiting: [UInt16: (sent: ContinuousClock.Instant, done: CheckedContinuation<Duration?, any Error>)] = [:]

    public init(isIPv4: Bool) throws {
        let fd = isIPv4 ? socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP) : socket(AF_INET6, SOCK_DGRAM, IPPROTO_ICMPV6)
        guard fd >= 0 else { throw SystemError(code: errno) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        self.fd = fd
        self.isIPv4 = isIPv4
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(fd) }
        source.activate()
    }

    deinit { source.cancel() }

    /// The time to answer, or nil when nothing came back within `timeout`.
    public func ping(_ address: IPAddress, timeout: Duration) async throws -> Duration? {
        guard address.isIPv4 == isIPv4, address.isSingleDevice else { throw SystemError(code: EADDRNOTAVAIL) }
        return try await withCheckedThrowingContinuation { done in
            queue.async { self.send(to: address, timeout: timeout, done: done) }
        }
    }

    private func send(to address: IPAddress, timeout: Duration, done: CheckedContinuation<Duration?, any Error>) {
        let sequence = nextSequence
        nextSequence &+= 1
        let packet = EchoPacket(marker: marker, sequence: sequence).encoded(isIPv4: isIPv4)
        let sent = ContinuousClock.now
        let result = address.withSocketAddress { sendto(fd, packet, packet.count, 0, $0, $1) }
        guard result >= 0 else { return done.resume(throwing: SystemError(code: errno)) }
        waiting[sequence] = (sent, done)
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        queue.asyncAfter(deadline: .now() + seconds) { self.waiting.removeValue(forKey: sequence)?.done.resume(returning: nil) }
    }

    private func receive() {
        var buffer = [UInt8](repeating: 0, count: 2048)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            let now = ContinuousClock.now
            guard let reply = EchoPacket.reply(Array(buffer.prefix(count)), isIPv4: isIPv4), reply.marker == marker,
                  let entry = waiting.removeValue(forKey: reply.sequence) else { continue }
            entry.done.resume(returning: now - entry.sent)
        }
    }
}
