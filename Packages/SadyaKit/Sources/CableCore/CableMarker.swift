import Foundation

/// The identity a cable's e-marker chip reports (USB Power Delivery "Discover
/// Identity" at SOP'). Bit layouts follow the USB PD R3.x specification tables
/// for the ID Header VDO, Passive Cable VDO and Active Cable VDO1.
public struct CableMarker: Codable, Hashable, Sendable {
    public enum Construction: String, Codable, Sendable { case passive, active }
    public enum Speed: Int, Codable, Sendable, Comparable {
        case usb2 = 0, gen1, gen2, gen3, gen4
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        /// Highest rate for a normal two-lane USB-C cable of this rating.
        public var label: String {
            switch self {
            case .usb2: "USB 2.0, 480 Mb/s"
            case .gen1: "USB 3.2 Gen 1, 5 Gb/s per lane"
            case .gen2: "USB 3.2 / USB4 Gen 2, 10 Gb/s per lane (20 Gb/s in all)"
            case .gen3: "USB4 Gen 3, 40 Gb/s"
            case .gen4: "USB4 Gen 4, 80 Gb/s"
            }
        }
    }
    public var vendorID: Int
    public var construction: Construction
    /// nil when the chip uses a value the specification reserves.
    public var speed: Speed?
    /// 3 or 5. nil when the chip leaves it at the default or reserved value.
    public var amps: Int?
    /// 20 or 50 (30 and 40 are deprecated and count as 20).
    public var maxVolts: Int
    public var extendedPower: Bool

    /// Highest charging power the chip vouches for.
    public var maxWatts: Int? {
        guard let amps else { return nil }
        return amps == 5 && maxVolts == 50 && extendedPower ? 240 : amps * 20
    }

    /// `vdos` in order: ID Header, Cert Stat, Product, Cable VDO.
    /// nil unless the ID header says this is a cable.
    public init?(vdos: [UInt32]) {
        guard vdos.count >= 4 else { return nil }
        let header = vdos[0], cable = vdos[3]
        switch (header >> 27) & 0b111 {
        case 3: construction = .passive
        case 4: construction = .active
        default: return nil
        }
        vendorID = Int(header & 0xFFFF)
        speed = Speed(rawValue: Int(cable & 0b111))
        switch (cable >> 5) & 0b11 { case 1: amps = 3; case 2: amps = 5; default: amps = nil }
        maxVolts = (cable >> 9) & 0b11 == 3 ? 50 : 20
        extendedPower = (cable >> 17) & 1 == 1
    }
}

public enum MarkerState: Codable, Hashable, Sendable {
    /// No chip answered. Normal for basic cables, and also what we see when
    /// the Mac had no reason to ask.
    case notReported
    /// The Mac lists a chip but gives no contents.
    case presentButUnread
    case read(CableMarker)
}
