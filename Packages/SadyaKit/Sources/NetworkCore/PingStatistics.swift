/// One ping and what came back.
public struct PingAttempt: Identifiable, Hashable, Sendable {
    public enum Outcome: Hashable, Sendable { case reply(Duration), noReply, failed(Int32) }
    public let id: Int
    public let outcome: Outcome
    public init(id: Int, outcome: Outcome) { self.id = id; self.outcome = outcome }
}

public struct PingStatistics: Equatable, Sendable {
    public let sent: Int
    public let received: Int
    public let fastest: Duration?
    public let average: Duration?
    public let slowest: Duration?

    public init(_ attempts: [PingAttempt]) {
        let times = attempts.compactMap { if case .reply(let time) = $0.outcome { time } else { nil } }
        sent = attempts.count
        received = times.count
        fastest = times.min()
        slowest = times.max()
        average = times.isEmpty ? nil : times.reduce(.zero, +) / times.count
    }

    /// Share of pings with no answer, from 0 to 1.
    public var loss: Double { sent == 0 ? 0 : Double(sent - received) / Double(sent) }
}
