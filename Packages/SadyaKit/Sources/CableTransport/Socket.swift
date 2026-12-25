import Foundation

enum SocketError: Error, Equatable { case failed(Int32), closed, timedOut }

/// A blocking stream socket. It closes when the last reference goes away, so
/// any thread holding one can safely call `shut()` to stop the others.
final class Socket: Sendable {
    let fd: Int32

    /// Takes ownership of `fd`. Calls give up after `idle` seconds without progress.
    init(_ fd: Int32, idle: Double) {
        self.fd = fd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
        setOption(SOL_SOCKET, SO_NOSIGPIPE, 1)
        setOption(SOL_SOCKET, SO_SNDBUF, 4 << 20)
        setOption(SOL_SOCKET, SO_RCVBUF, 4 << 20)
        setOption(IPPROTO_TCP, TCP_NODELAY, 1)
        setIdle(idle)
    }
    deinit { close(fd) }

    func shut() { shutdown(fd, SHUT_RDWR) }

    func setIdle(_ seconds: Double) {
        var t = timeval(tv_sec: Int(seconds), tv_usec: Int32(seconds.truncatingRemainder(dividingBy: 1) * 1e6))
        for name in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, name, &t, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    /// Best effort: a refused buffer size only costs speed.
    private func setOption(_ level: Int32, _ name: Int32, _ value: Int32) {
        var value = value
        setsockopt(fd, level, name, &value, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Reads what is there, at least one byte.
    func readSome(_ buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        while true {
            let n = recv(fd, buffer.baseAddress, buffer.count, 0)
            if n > 0 { return n }
            if n == 0 { throw SocketError.closed }
            if errno != EINTR { throw Self.error(errno) }
        }
    }

    /// `deadline` also stops a peer that trickles bytes to stay alive.
    func read(_ count: Int, deadline: Double) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { buffer in
            var done = 0
            while done < count {
                guard now() < deadline else { throw SocketError.timedOut }
                done += try readSome(UnsafeMutableRawBufferPointer(rebasing: buffer[done...]))
            }
        }
        return data
    }

    func write(_ buffer: UnsafeRawBufferPointer, deadline: Double) throws {
        var done = 0
        while done < buffer.count {
            guard now() < deadline else { throw SocketError.timedOut }
            let n = send(fd, buffer.baseAddress! + done, buffer.count - done, 0)
            if n >= 0 { done += n } else if errno != EINTR { throw Self.error(errno) }
        }
    }

    func write(_ data: Data, deadline: Double) throws {
        try data.withUnsafeBytes { try write($0, deadline: deadline) }
    }

    private static func error(_ code: Int32) -> SocketError {
        switch code {
        case EAGAIN: .timedOut
        case EPIPE, ECONNRESET, ENOTCONN: .closed
        default: .failed(code)
        }
    }
}

/// Seconds on a clock that never jumps.
func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

/// A Unix socket path or an IPv4 loopback port.
enum Address {
    case unix(String)
    case loopback(UInt16)

    private func withSockaddr<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        switch self {
        case .unix(let path):
            var a = sockaddr_un()
            a.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(path.utf8)
            guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { throw SocketError.failed(ENAMETOOLONG) }
            withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
            return Self.call(&a, body)
        case .loopback(let port):
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
            return Self.call(&a, body)
        }
    }
    private static func call<A, T>(_ address: inout A, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<A>.size)) }
        }
    }
    private var family: Int32 { if case .unix = self { AF_UNIX } else { AF_INET } }

    func connect(idle: Double) throws -> Socket {
        let fd = socket(family, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.failed(errno) }
        let s = Socket(fd, idle: idle)
        guard try withSockaddr({ Darwin.connect(fd, $0, $1) }) == 0 else { throw SocketError.failed(errno) }
        return s
    }

    /// A non-blocking listening socket. The caller closes it.
    func listen() throws -> Int32 {
        let fd = socket(family, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.failed(errno) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        guard try withSockaddr({ bind(fd, $0, $1) }) == 0, Darwin.listen(fd, 4) == 0 else {
            let code = errno
            close(fd)
            throw SocketError.failed(code)
        }
        return fd
    }
}

/// Runs blocking work on its own thread, away from Swift's shared pool.
func startThread(_ name: String, _ body: @escaping @Sendable () -> Void) {
    let thread = Thread { autoreleasepool(invoking: body) }
    thread.name = name
    thread.qualityOfService = .userInitiated
    thread.start()
}
