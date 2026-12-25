import CableCore
import CableMac
import CableTransport
import Dispatch

/// Where the cable tester gets its facts. Swapped for samples and tests.
struct CableSources: Sendable {
    var snapshots: @Sendable (_ phoneModel: String?) async -> [PortSnapshot]
    var phones: @Sendable () async throws -> [USBPhone]
    var hello: @Sendable (USBPhone) async throws -> Wire.Hello
    var measure: @Sendable (USBPhone, @escaping @Sendable (Double) -> Void) async throws -> SpeedMeasurement
    var share: @Sendable (Wire.Library, USBPhone) async throws -> Void

    static let live = CableSources(
        snapshots: {
            dispatchPrecondition(condition: .notOnQueue(.main))
            return PortReader.snapshots(phoneModel: $0)
        },
        phones: { try await USBPhoneLink.phones() },
        hello: { try await USBPhoneLink.hello($0) },
        measure: { try await USBPhoneLink.measure($0, progress: $1) },
        share: { try await USBPhoneLink.share($0, with: $1) })
}

/// Which port the one attached iPhone is on.
enum PhonePort: Equatable {
    case port(Int)
    /// Two iPhones, one behind a hub, or one plugged in a moment ago.
    case unclear

    /// The reader names a device only when it is certain what is plugged
    /// straight into that port.
    static func find(in ports: [PortSnapshot]) -> PhonePort {
        let named = ports.filter { $0.connected && $0.device?.name.hasPrefix("iPhone") == true }
        return named.count == 1 ? .port(named[0].portNumber) : .unclear
    }
}
