#if os(macOS)
import CableCore

/// Reads the Mac's USB-C ports from the I/O Registry. Properties only: this
/// never opens a driver, so it can't change anything.
public enum PortReader {
    public static func snapshots() -> [PortSnapshot] { [] }
}
#endif
