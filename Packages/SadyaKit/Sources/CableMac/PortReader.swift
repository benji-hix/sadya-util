#if os(macOS)
import CableCore
import Foundation

/// Reads the Mac's USB-C ports from the I/O Registry. Properties only: this
/// never opens a driver, so it can't change anything.
public enum PortReader {
    /// One entry per built-in USB-C port, sorted by number. Pass the model the
    /// phone's app reports (such as "iPhone19,4") to fill in its speed limit.
    public static func snapshots(phoneModel: String? = nil) -> [PortSnapshot] {
        PortParser.snapshots(.read(), phoneModel: phoneModel)
    }

    /// The raw values behind `snapshots`, as JSON for test fixtures. Holds only
    /// allow-listed keys: no serial numbers, UUIDs or personal names.
    public static func dump() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(RegistryProperties.read())
    }
}
#endif
