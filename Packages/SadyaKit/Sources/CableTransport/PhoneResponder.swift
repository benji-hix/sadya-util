import CableCore

/// The iPhone's side of the test. Listens on loopback only, where macOS's USB
/// service delivers connections, so nothing on the network can reach it.
public actor PhoneResponder {
    /// The Mac opens one connection per operation, so `macConnected` and
    /// `macDisconnected` come in pairs around each check, test or share.
    public enum Event: Sendable {
        case listening
        case macConnected
        /// A test direction started. A full test sends this twice.
        case testing
        /// The Mac-to-iPhone half, as counted here. It is the last half of a
        /// full test. The Mac counts the other half.
        case testFinished(Wire.TestResult)
        case library(Wire.Library)
        case macDisconnected
        /// The app can't listen. Call `start()` to try again.
        case failed(String)
    }
    /// Stays open across `stop()` and `start()`. Meant for one reader.
    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let model: String
    private let port: UInt16
    private let idle: Double
    private var server: PhoneServer?

    public init(model: String, port: UInt16 = Wire.port) { self.init(model: model, port: port, idle: 15) }

    init(model: String, port: UInt16, idle: Double) {
        self.model = model; self.port = port; self.idle = idle
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
    }
    deinit {
        server?.stop()
        continuation.finish()
    }

    /// Safe to call at any time. Opens a fresh socket, since iOS may have
    /// killed the old one in the background, unless a test is running.
    public func start() {
        if let server, server.isBusy { return }
        stop()
        do {
            server = try PhoneServer(model: model, port: port, idle: idle) { [continuation] in continuation.yield($0) }
            continuation.yield(.listening)
        } catch {
            continuation.yield(.failed(PhoneServer.cannotListen))
        }
    }
    /// Closes the listening socket and any connection before returning.
    public func stop() {
        server?.stop()
        server = nil
    }

    /// For tests: the port in use, and the listening socket so they can break it.
    var boundPort: UInt16 { server?.port ?? 0 }
    var listener: Int32 { server?.listener ?? -1 }
}
