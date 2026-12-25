import CableCore

/// The iPhone's side of the test. Listens on loopback only, where macOS's USB
/// service delivers connections, so nothing on the network can reach it.
public actor PhoneResponder {
    public enum Event: Sendable {
        case listening
        case macConnected
        case testing
        case testFinished(Wire.TestResult)
        case library(Wire.Library)
        case macDisconnected
        case failed(String)
    }
    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let model: String
    private let port: UInt16

    public init(model: String, port: UInt16 = Wire.port) {
        self.model = model; self.port = port
        (events, continuation) = AsyncStream.makeStream()
    }
    public func start() {}
    public func stop() {}
}
