import Foundation

/// Decides whether a microphone heard someone, from loudness readings.
public struct MicrophoneJudge: Sendable {
    /// Digital silence. A working microphone always has some noise.
    static let silence: Float = -110
    static let rise: Float = 15
    static let quietest: Float = -55
    static let needed = 4
    /// The first readings come from a microphone that is still starting up.
    static let ignored = 3
    /// Readings to hear before deciding how quiet the room is.
    static let settled = 10

    private var levels: [Float] = []
    private var count = 0
    public init() {}

    /// `level` is in dB below full scale.
    public mutating func add(_ level: Float) {
        count += 1
        if count > Self.ignored { levels.append(max(level, -160)) }
    }

    public var latest: Float? { levels.last }

    public var hasSignal: Bool { levels.contains { $0 > Self.silence } }

    /// Several readings clearly above the room's own noise.
    public var heard: Bool {
        let live = levels.filter { $0 > Self.silence }.sorted()
        guard live.count >= Self.settled + Self.needed else { return false }
        let floor = live[live.count / 10]
        return live.count { $0 >= floor + Self.rise && $0 >= Self.quietest } >= Self.needed
    }

    public static func decibels(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return -160 }
        let power = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        return power > 0 ? max(-160, 10 * log10(power)) : -160
    }
}

/// Decides whether a three-axis sensor follows the phone as it is turned.
/// A stuck sensor keeps reporting, so each axis has to change.
public struct AxisJudge: Sendable {
    public enum Sensor: String, Sendable, CaseIterable {
        case accelerometer = "Accelerometer", gyroscope = "Gyroscope", compass = "Compass"
        /// Change needed on each axis, in g, radians per second and microtesla.
        var span: Double {
            switch self {
            case .accelerometer: 0.8
            case .gyroscope: 1
            case .compass: 15
            }
        }
    }

    public let sensor: Sensor
    private var low = [Double](repeating: .infinity, count: 3)
    private var high = [Double](repeating: -.infinity, count: 3)

    public init(_ sensor: Sensor) { self.sensor = sensor }

    public mutating func add(_ x: Double, _ y: Double, _ z: Double) {
        for (axis, value) in [x, y, z].enumerated() where value.isFinite {
            low[axis] = min(low[axis], value)
            high[axis] = max(high[axis], value)
        }
    }

    /// From 0 to 1, held back by the axis that has changed least.
    public var progress: Double {
        zip(low, high).map { $0.0 <= $0.1 ? min(1, ($0.1 - $0.0) / sensor.span) : 0 }.min() ?? 0
    }
    public var passed: Bool { progress >= 1 }
}

/// Needs several believable readings, in kilopascals. A sealed sensor with a
/// fixed value can't be told apart here.
public struct PressureJudge: Sendable {
    static let believable = 30.0...115.0
    private var readings: [Double] = []
    public init() {}
    public mutating func add(_ kilopascals: Double) { readings.append(kilopascals) }
    public var latest: Double? { readings.last }
    /// Nil until there are enough readings.
    public var passed: Bool? {
        readings.count < 3 ? nil : readings.suffix(3).allSatisfy(Self.believable.contains)
    }
}

/// Needs to see both states, ending in the second, so a stuck sensor fails.
public struct CoverJudge: Sendable {
    public private(set) var wasCovered = false
    public private(set) var passed = false
    private var wasClear = false
    public init() {}
    public mutating func add(isCovered: Bool) {
        if isCovered { if wasClear { wasCovered = true } } else { wasClear = true; if wasCovered { passed = true } }
    }
}

public struct HingeJudge: Sendable {
    public private(set) var sawClosed = false
    public private(set) var sawOpen = false
    public init() {}
    public mutating func add(isClosed: Bool, isFullyOpen: Bool) {
        if isClosed { sawClosed = true }
        if isFullyOpen { sawOpen = true }
    }
    public var passed: Bool { sawClosed && sawOpen }
}
