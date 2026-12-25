import CableCore
import Foundation
import Synchronization

/// One listening socket, from start to stop. One Mac at a time.
final class PhoneServer: Sendable {
    static let cannotListen = "Couldn't get ready for the Mac. Close Sadya Util and open it again."
    typealias Emit = @Sendable (PhoneResponder.Event) -> Void
    private struct State { var listener: Int32; var stopped = false; var session: Session? }

    let port: UInt16
    private let model: String
    private let idle: Double
    private let emit: Emit
    private let state: Mutex<State>
    /// Shutting one end wakes the listening thread, which polls the other.
    private let wake: (Socket, Socket)
    private let finished = DispatchGroup()

    init(model: String, port: UInt16, idle: Double, emit: @escaping Emit) throws {
        self.model = model; self.idle = idle; self.emit = emit
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw SocketError.failed(errno) }
        wake = (Socket(pair[0], idle: idle), Socket(pair[1], idle: idle))
        let fd = try Address.loopback(port).listen()
        self.port = Self.localAddress(fd).port
        state = Mutex(State(listener: fd))
        finished.enter()
        startThread("Sadya listener") { self.listen(); self.finished.leave() }
    }

    var isBusy: Bool { state.withLock { $0.session?.isBusy ?? false } }
    var listener: Int32 { state.withLock { $0.listener } }

    func stop() {
        let session = state.withLock { $0.stopped = true; return $0.session }
        session?.socket.shut()
        wake.0.shut()
        finished.wait()
        session?.finished.wait()
    }

    private func listen() {
        var fd = listener
        defer { if fd >= 0 { close(fd) } }
        while true {
            var polled = [fd, wake.1.fd].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            // Looks once a second regardless, as a killed socket may not wake this.
            _ = poll(&polled, 2, 1000)
            if state.withLock({ $0.stopped }) { return }
            let accepted = accept(fd, nil, nil)
            if accepted >= 0 {
                admit(Socket(accepted, idle: idle))
            } else if errno != EAGAIN, errno != EINTR {
                // iOS kills sockets of a paused app. Replace it, without spinning if that keeps failing.
                close(fd)
                fd = -1
                usleep(100_000)
                guard let new = try? Address.loopback(port).listen() else { return emit(.failed(Self.cannotListen)) }
                fd = new
                state.withLock { $0.listener = new }
            }
        }
    }

    /// A new connection replaces one that is only waiting. One in the middle of
    /// a test gets a second to notice its Mac has gone; if it hasn't, the new
    /// one is refused.
    private func admit(_ socket: Socket) {
        if let old = state.withLock({ $0.session }) {
            if !old.isBusy { old.socket.shut() }
            guard old.finished.wait(timeout: .now() + 1) == .success else { return socket.shut() }
        }
        let session = Session(socket: socket, idle: idle, model: model, emit: emit)
        // Started under the lock, so `stop()` never waits for one that didn't start.
        state.withLock {
            guard !$0.stopped else { return }
            $0.session = session
            session.start()
        }
    }

    static func localAddress(_ fd: Int32) -> (host: UInt32, port: UInt16) {
        var a = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }
        return (UInt32(bigEndian: a.sin_addr.s_addr), UInt16(bigEndian: a.sin_port))
    }
}

/// One connection from the Mac.
private final class Session: Sendable {
    let socket: Socket
    let finished = DispatchGroup()
    private let link: FrameLink
    private let model: String
    private let emit: PhoneServer.Emit
    private let busy = Mutex(false)
    var isBusy: Bool { busy.withLock { $0 } }

    init(socket: Socket, idle: Double, model: String, emit: @escaping PhoneServer.Emit) {
        self.socket = socket; self.model = model; self.emit = emit
        link = FrameLink(socket: socket, idle: idle)
    }

    func start() {
        finished.enter()
        startThread("Sadya connection") {
            do { try self.serve() } catch is SocketError {} catch { try? self.link.send(.failure) }
            self.socket.shut()
            self.finished.leave()
        }
    }

    private func serve() throws {
        let mac = try link.payload(Wire.Hello.self, length: link.expect(.hello))
        // Answer even a mismatched Mac, so it can say what is wrong.
        try link.send(.hello, json: Wire.Hello(model: model))
        guard mac.app == "sadya-util", mac.version == Wire.version else { return }
        emit(.macConnected)
        defer { emit(.macDisconnected) }
        while true {
            let h = try link.header()
            setBusy(true)
            defer { setBusy(false) }
            switch h.kind {
            case .startReceive:
                let seconds = try link.payload(Wire.TestRequest.self, length: h.length).safeSeconds
                emit(.testing)
                let start = now()
                let bytes = try link.sendData(seconds: seconds)
                try link.send(.done, json: Wire.TestResult(bytes: bytes, seconds: now() - start))
            case .startSend:
                let seconds = try link.payload(Wire.TestRequest.self, length: h.length).safeSeconds
                emit(.testing)
                let received = try link.receiveData(seconds: seconds)
                guard received.doneLength == 0 else { throw ProtocolError() }
                emit(.testFinished(received.counted))
                // The Mac may reconnect as soon as it has the answer.
                setBusy(false)
                try link.send(.done, json: received.counted)
            case .library:
                emit(.library(try link.payload(Wire.Library.self, length: h.length, max: Wire.maxPayload)))
                setBusy(false)
                try link.send(.done)
            default: throw ProtocolError()
            }
        }
    }
    private func setBusy(_ value: Bool) { busy.withLock { $0 = value } }
}
