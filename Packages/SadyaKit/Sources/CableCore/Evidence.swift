import Foundation

/// How we know something. The apps always show this next to a value.
public enum Evidence: String, Codable, Sendable, CaseIterable {
    /// Reported by the Mac's port hardware or the cable's own chip.
    case read
    /// Timed by moving data through the cable.
    case measured
    /// Worked out from other facts. Could be wrong.
    case inferred
    /// Nothing available says either way.
    case unknown

    public var label: String { rawValue.capitalized }
}

public struct Finding: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case dataSpeed, measuredSpeed, video, thunderbolt, power, marker, construction
    }
    public var kind: Kind
    public var value: String
    public var evidence: Evidence
    public var detail: String
    public var id: String { kind.rawValue }
    public var title: String {
        switch kind {
        case .dataSpeed: "Data speed"
        case .measuredSpeed: "Speed test"
        case .video: "Video"
        case .thunderbolt: "Thunderbolt / USB4"
        case .power: "Charging"
        case .marker: "Cable chip"
        case .construction: "Cable type"
        }
    }
    public init(_ kind: Kind, _ value: String, _ evidence: Evidence, _ detail: String) {
        self.kind = kind; self.value = value; self.evidence = evidence; self.detail = detail
    }
}
