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

/// Every call opens its own connection to the phone and closes it when done.
/// They throw `USBPhoneError`, or `CancellationError` when the task is cancelled.
public enum USBPhoneLink {
    private static let client = PhoneClient(connect: Usbmux().connect)

    /// iPhones attached by USB right now.
    public static func phones() async throws -> [USBPhone] { try await cancellable { _ in try Usbmux().phones() } }
    /// Checks that Sadya Util is open on the phone.
    public static func hello(_ phone: USBPhone) async throws -> Wire.Hello { try await client.hello(phone) }
    /// Times both directions, phone to Mac first. `progress` gets 0...1 on a
    /// background thread. Cancelling the task stops it.
    public static func measure(_ phone: USBPhone, secondsEachWay: Double = 3,
                               progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SpeedMeasurement {
        try await client.measure(phone, seconds: secondsEachWay, progress: progress)
    }
    /// Throws `Wire.WireError.tooLarge` if the library doesn't fit in one frame (1 MB).
    public static func share(_ library: Wire.Library, with phone: USBPhone) async throws {
        try await client.share(library, with: phone)
    }
}
#endif
