import Foundation

/// A computer the user saved so they can wake it later.
public struct WakeComputer: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var mac: MACAddress
    /// Its usual IP address, if the user gave one.
    public var address: IPv4Address?

    public init(id: UUID = UUID(), name: String, mac: MACAddress, address: IPv4Address?) {
        self.id = id
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? "Unnamed computer" : String(trimmed.prefix(100))
        self.mac = mac
        self.address = address
    }
}
