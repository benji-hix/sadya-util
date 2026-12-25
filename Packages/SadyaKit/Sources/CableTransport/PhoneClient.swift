#if os(macOS)
import CableCore
import Foundation
import Synchronization

/// The Mac's side of the test. Each call opens its own connection and closes
/// it at the end, so a quiet Mac holds nothing open.
struct PhoneClient: Sendable {
    var connect: @Sendable (USBPhone) throws -> Socket
    var idle = 15.0
    /// An app iOS has paused may still accept connections but never answers.
    var helloWait = 3.0

    func hello(_ phone: USBPhone) async throws -> Wire.Hello {
        try await run(phone) { _, hello in hello }
    }

    func measure(_ phone: USBPhone, seconds: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeedMeasurement {
        let request = Wire.TestRequest(seconds: Wire.TestRequest(seconds: seconds).safeSeconds)
        return try await run(phone) { link, _ in
            var last = 0.0
            func report(_ value: Double) {
                if value >= last + 0.01 { last = value; progress(value) }
            }
            // Phone to Mac: our own count is the result.
            try link.send(.startReceive, json: request)
            let received = try link.receiveData(seconds: request.seconds) { report($0 / 2) }
            let sent = try link.payload(Wire.TestResult.self, length: received.doneLength)
            guard sent.bytes == received.total else { throw ProtocolError() }
            let fromPhone = try Self.rate(received.counted, atMost: received.total)

            // Mac to phone: the phone's count is the result.
            let start = now()
            try link.send(.startSend, json: request)
            let total = try link.sendData(seconds: request.seconds) { report(0.5 + $0 * 0.48) }
            try link.send(.done)
            let result = try link.payload(Wire.TestResult.self, length: link.expect(.done))
            // Its timing has to fit what our own clock saw.
            let elapsed = now() - start
            guard result.seconds <= elapsed, result.bytes == 0
                    || result.seconds >= (elapsed - FrameLink.warmUp(request.seconds)) / 2 else { throw ProtocolError() }
            let toPhone = try Self.rate(result, atMost: total)
            report(1)
            return SpeedMeasurement(toPhoneBitsPerSecond: toPhone, fromPhoneBitsPerSecond: fromPhone)
        }
    }

    func share(_ library: Wire.Library, with phone: USBPhone) async throws {
        let data = try JSONEncoder().encode(library)
        guard data.count <= Wire.maxPayload else { throw Wire.WireError.tooLarge }
        try await run(phone) { link, _ in
            try link.send(.library, data)
            guard try link.expect(.done) == 0 else { throw ProtocolError() }
        }
    }

    /// No data after the warm-up means the link stalled, which is not a speed.
    private static func rate(_ r: Wire.TestResult, atMost total: Int) throws -> Double {
        guard r.bytes <= total, r.seconds.isFinite else { throw ProtocolError() }
        guard r.bytes > 0, r.seconds > 0 else { throw USBPhoneError.disconnected }
        return r.bitsPerSecond
    }

    private func run<T: Sendable>(_ phone: USBPhone, _ body: @escaping @Sendable (FrameLink, Wire.Hello) throws -> T) async throws -> T {
        try await cancellable { canceller in
            let socket = try connect(phone)
            try canceller.register(socket)
            defer { socket.shut() }
            socket.setIdle(helloWait)
            let first = FrameLink(socket: socket, idle: helloWait)
            try first.send(.hello, json: Wire.Hello(model: "Mac"))
            let hello: Wire.Hello
            do {
                hello = try first.payload(Wire.Hello.self, length: first.expect(.hello))
            } catch SocketError.timedOut { throw USBPhoneError.appNotOpen }
            guard hello.app == "sadya-util", hello.version == Wire.version else { throw USBPhoneError.versionMismatch }
            socket.setIdle(idle)
            return try body(FrameLink(socket: socket, idle: idle), hello)
        }
    }
}

/// Lets a cancelled task stop a thread that is blocked on a socket.
final class Canceller: Sendable {
    private struct State { var cancelled = false; var socket: Socket? }
    private let state = Mutex(State())
    var isCancelled: Bool { state.withLock { $0.cancelled } }

    func register(_ socket: Socket) throws {
        try state.withLock {
            guard !$0.cancelled else { throw CancellationError() }
            $0.socket = socket
        }
    }
    func cancel() { state.withLock { $0.cancelled = true; $0.socket?.shut() } }
}

/// Runs blocking work on a thread. Cancelling always ends in
/// `CancellationError`; link failures become a `USBPhoneError`.
func cancellable<T: Sendable>(_ body: @escaping @Sendable (Canceller) throws -> T) async throws -> T {
    let canceller = Canceller()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            startThread("Sadya USB link") {
                let result = Result { try body(canceller) }.mapError { error -> any Error in
                    switch error {
                    case is SocketError: USBPhoneError.disconnected
                    case is ProtocolError, is Wire.WireError: USBPhoneError.versionMismatch
                    default: error
                    }
                }
                continuation.resume(with: canceller.isCancelled ? .failure(CancellationError()) : result)
            }
        }
    } onCancel: { canceller.cancel() }
}
#endif
