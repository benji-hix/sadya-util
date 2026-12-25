import CableCore
import Foundation

/// The peer broke the rules in `WireProtocol`.
struct ProtocolError: Error {}

/// Frames and the timed transfer, shared by both ends.
struct FrameLink {
    let socket: Socket
    /// Longest wait without progress.
    let idle: Double
    /// Cap on every small JSON payload.
    static let maxSmall = 4096
    /// Extra time for data already in buffers to arrive after the sender stops.
    static let drain = 3.0

    func send(_ kind: Wire.Kind, _ payload: Data = Data()) throws {
        guard payload.count <= Wire.maxPayload else { throw Wire.WireError.tooLarge }
        try socket.write(Wire.header(kind, length: payload.count) + payload, deadline: now() + idle)
    }
    func send(_ kind: Wire.Kind, json: some Encodable) throws { try send(kind, JSONEncoder().encode(json)) }

    func header() throws -> (kind: Wire.Kind, length: Int) {
        try Wire.parseHeader(socket.read(5, deadline: now() + idle))
    }
    func payload<T: Decodable>(_ type: T.Type, length: Int, max: Int = maxSmall) throws -> T {
        guard length <= max else { throw ProtocolError() }
        let data = try socket.read(length, deadline: now() + idle)
        do { return try JSONDecoder().decode(type, from: data) } catch { throw ProtocolError() }
    }
    /// Reads a header that must be of this kind. Returns the payload length.
    func expect(_ kind: Wire.Kind) throws -> Int {
        let h = try header()
        guard h.kind == kind else { throw ProtocolError() }
        return h.length
    }

    /// Left out of the timing at the start of a test.
    static func warmUp(_ seconds: Double) -> Double { min(0.3, seconds / 4) }

    /// Sends `data` frames until the time or byte cap. Returns the bytes sent.
    func sendData(seconds: Double, progress: (Double) -> Void = { _ in }) throws -> Int {
        var frame = [UInt8](Wire.header(.data, length: Wire.maxPayload)) + [UInt8](repeating: 0, count: Wire.maxPayload)
        frame.withUnsafeMutableBytes { arc4random_buf($0.baseAddress! + 5, Wire.maxPayload) }
        return try frame.withUnsafeBytes { frame in
            let start = now()
            var sent = 0
            while now() - start < seconds, sent + Wire.maxPayload <= Wire.maxBytes {
                try socket.write(frame, deadline: start + seconds + idle)
                sent += Wire.maxPayload
                progress(min((now() - start) / seconds, 1))
            }
            return sent
        }
    }

    /// Receives `data` frames up to the `done` header. `counted` leaves out a
    /// short warm-up: it runs from the end of that to the arrival of `done`,
    /// so only bytes that got here are credited, over all the time they took.
    func receiveData(seconds: Double, progress: (Double) -> Void = { _ in }) throws
        -> (total: Int, counted: Wire.TestResult, doneLength: Int) {
        let warmUp = Self.warmUp(seconds)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Wire.maxPayload, alignment: 16)
        defer { buffer.deallocate() }
        var total = 0, counted = 0
        var first: Double?, countingSince: Double?
        while true {
            let h = try header()
            let start = first ?? now()
            first = start
            if h.kind == .done {
                let window = countingSince.map { now() - $0 } ?? 0
                return (total, Wire.TestResult(bytes: counted, seconds: window), h.length)
            }
            guard h.kind == .data, h.length > 0, total + h.length <= Wire.maxBytes else { throw ProtocolError() }
            var left = h.length
            while left > 0 {
                let n = try socket.readSome(UnsafeMutableRawBufferPointer(rebasing: buffer[..<left]))
                left -= n
                total += n
                let t = now()
                if countingSince != nil { counted += n } else if t - start >= warmUp { countingSince = t }
                guard t - start < seconds + Self.drain else { throw SocketError.timedOut }
                progress(min((t - start) / seconds, 1))
            }
        }
    }
}
