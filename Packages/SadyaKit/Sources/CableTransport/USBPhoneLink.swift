#if os(macOS)
import CableCore

/// An iPhone attached by cable. Never one reached over Wi-Fi.
public struct USBPhone: Sendable, Hashable, Identifiable {
    /// macOS's temporary number for this attachment.
    public var id: Int
    public init(id: Int) { self.id = id }
}

public enum USBPhoneError: Error, Sendable, Equatable {
    /// macOS's USB service couldn't be reached.
    case serviceUnavailable
    case phoneNotFound
    /// The phone is attached but Sadya Util isn't open on it.
    case appNotOpen
    /// The apps on the two devices don't match.
    case versionMismatch
    case disconnected
}

public enum USBPhoneLink {
    /// iPhones attached by USB right now.
    public static func phones() async throws -> [USBPhone] { throw USBPhoneError.serviceUnavailable }
    /// Checks that Sadya Util is open on the phone.
    public static func hello(_ phone: USBPhone) async throws -> Wire.Hello { throw USBPhoneError.serviceUnavailable }
    /// Times both directions. `progress` gets 0...1. Cancelling the task stops it.
    public static func measure(_ phone: USBPhone, secondsEachWay: Double = 3,
                               progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SpeedMeasurement {
        throw USBPhoneError.serviceUnavailable
    }
    public static func share(_ library: Wire.Library, with phone: USBPhone) async throws { throw USBPhoneError.serviceUnavailable }
}
#endif
