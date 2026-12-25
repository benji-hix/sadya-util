import Foundation

/// What the Mac says about one USB-C port right now. Readers must leave a
/// field nil or empty when unsure, and must ignore leftovers on idle ports.
public struct PortSnapshot: Codable, Hashable, Sendable, Identifiable {
    public enum Transport: String, Codable, Sendable { case cc = "CC", usb2 = "USB2", usb3 = "USB3", cio = "CIO", displayPort = "DisplayPort" }
    public struct Charger: Codable, Hashable, Sendable {
        public var name: String?
        public var volts: Double
        public var amps: Double
        public init(name: String?, volts: Double, amps: Double) { self.name = name; self.volts = volts; self.amps = amps }
    }
    public struct Device: Codable, Hashable, Sendable {
        public var name: String
        /// Negotiated USB speed in bits per second.
        public var linkBitsPerSecond: Double?
        /// Fastest USB rate the device itself supports, only when known.
        public var deviceLimitBitsPerSecond: Double?
        public init(name: String, linkBitsPerSecond: Double?, deviceLimitBitsPerSecond: Double?) {
            self.name = name; self.linkBitsPerSecond = linkBitsPerSecond; self.deviceLimitBitsPerSecond = deviceLimitBitsPerSecond
        }
    }
    public var portNumber: Int
    public var connected: Bool
    public var active: Set<Transport> = []
    /// Port-level USB 3 generation: 1 = 5 Gb/s, 2 = 10 Gb/s.
    public var usb3Generation: Int?
    /// Thunderbolt/USB4 cable rate the controller reports, in Gb/s (20/40/80).
    public var thunderboltGbps: Int?
    public var marker: MarkerState = .notReported
    /// Power flowing INTO the Mac on this port.
    public var charger: Charger?
    /// Device plugged straight into this port, only when the match is certain.
    public var device: Device?
    public var id: Int { portNumber }
    public init(portNumber: Int, connected: Bool) { self.portNumber = portNumber; self.connected = connected }
}

public struct SpeedMeasurement: Codable, Hashable, Sendable {
    public var toPhoneBitsPerSecond: Double
    public var fromPhoneBitsPerSecond: Double
    public init(toPhoneBitsPerSecond: Double, fromPhoneBitsPerSecond: Double) {
        self.toPhoneBitsPerSecond = toPhoneBitsPerSecond; self.fromPhoneBitsPerSecond = fromPhoneBitsPerSecond
    }
    public var best: Double { max(toPhoneBitsPerSecond, fromPhoneBitsPerSecond) }
}

public enum Rate {
    /// 480 Mb/s, 10 Gb/s, 3.2 Gb/s
    public static func text(_ bps: Double) -> String {
        if bps >= 1e9 {
            let g = (bps / 1e8).rounded() / 10
            return g == g.rounded() ? "\(Int(g)) Gb/s" : "\(g) Gb/s"
        }
        return "\(Int((bps / 1e6).rounded())) Mb/s"
    }
}
