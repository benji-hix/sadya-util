import Foundation

/// How long to keep the screen on before letting the iPhone lock by itself.
public enum AwakeLimit: String, CaseIterable, Identifiable, Sendable {
    case oneHour, fourHours, eightHours, untilStopped

    public var id: String { rawValue }
    public var duration: TimeInterval? {
        switch self {
        case .oneHour: 3600
        case .fourHours: 4 * 3600
        case .eightHours: 8 * 3600
        case .untilStopped: nil
        }
    }
    public var title: String {
        switch self {
        case .oneHour: "1 hour"
        case .fourHours: "4 hours"
        case .eightHours: "8 hours"
        case .untilStopped: "Until I stop it"
        }
    }
}

/// What the iPhone reports about itself at one moment.
public struct PhoneConditions: Equatable, Sendable {
    /// 0...1, or nil when the iPhone doesn't say.
    public var batteryLevel: Double?
    public var isPluggedIn: Bool
    public var isHot: Bool

    public init(batteryLevel: Double?, isPluggedIn: Bool, isHot: Bool) {
        self.batteryLevel = batteryLevel
        self.isPluggedIn = isPluggedIn
        self.isHot = isHot
    }
}

public enum PauseReason: Equatable, Sendable { case hot, lowBattery }

public enum AwakeState: Equatable, Sendable {
    case off
    case awake
    /// Still wanted, but the iPhone may lock until the condition clears.
    case paused(PauseReason)
    /// The time limit ran out.
    case finished
}

/// Decides whether the screen should be held on. Always starts off, and is
/// never saved, so reopening the app can't keep a phone awake by surprise.
public struct AwakeSession: Equatable, Sendable {
    /// At or below this, an unplugged iPhone is allowed to lock.
    public static let lowBattery = 0.20

    public private(set) var state: AwakeState = .off
    public private(set) var endsAt: Date?

    public init() {}

    public var isOn: Bool {
        switch state {
        case .awake, .paused: true
        case .off, .finished: false
        }
    }

    /// Starting again, or picking another limit, counts from `now`.
    public mutating func start(limit: AwakeLimit, now: Date, conditions: PhoneConditions) {
        endsAt = limit.duration.map(now.addingTimeInterval)
        state = .awake
        update(now: now, conditions: conditions)
    }

    public mutating func stop() {
        state = .off
        endsAt = nil
    }

    public mutating func update(now: Date, conditions: PhoneConditions) {
        guard isOn else { return }
        if let endsAt, now >= endsAt {
            state = .finished
            self.endsAt = nil
        } else if conditions.isHot {
            state = .paused(.hot)
        } else if !conditions.isPluggedIn, let level = conditions.batteryLevel, level <= Self.lowBattery {
            state = .paused(.lowBattery)
        } else {
            state = .awake
        }
    }
}
