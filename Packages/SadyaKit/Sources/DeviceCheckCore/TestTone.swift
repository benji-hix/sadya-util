import Foundation

/// A short sweep from low to high, quiet enough for any speaker and faded at
/// both ends. Apps can't see how loud it really is, so the limits are fixed here.
public struct TestTone: Sendable {
    public enum Target: Sendable { case loudspeaker, earpiece }
    public enum Channels: Sendable { case both, left, right }

    /// A quarter of full scale. Nothing here ever goes above it.
    public static let loudest: Float = 0.25
    public static let seconds = 3.0
    static let fade = 0.15
    static let low = 300.0, high = 3000.0

    public let amplitude: Float
    public let channels: Channels

    /// `volume` is the system volume from 0 to 1, or nil when it can't be read.
    public init(_ target: Target, volume: Float?, channels: Channels = .both) {
        var level = target == .earpiece ? Self.loudest * 0.4 : Self.loudest
        if (volume ?? 1) > 0.5 { level /= 2 }
        amplitude = level
        self.channels = channels
    }

    public func samples(rate: Double) -> [Float] {
        let count = Int(Self.seconds * rate)
        let ratio = log(Self.high / Self.low)
        return (0..<count).map { index in
            let time = Double(index) / rate
            let phase = 2 * .pi * Self.low * Self.seconds / ratio * (exp(time / Self.seconds * ratio) - 1)
            let edge = min(1, time / Self.fade, (Self.seconds - time) / Self.fade)
            return amplitude * Float(edge * sin(phase))
        }
    }
}
