/// One tool inside Sadya Util. To add a tool, add a case here and give each
/// app a screen for it in its `UtilityScreen` switch.
public enum Utility: String, CaseIterable, Identifiable, Sendable {
    case cableTester

    public var id: String { rawValue }
    public var title: String {
        switch self { case .cableTester: "Cable Tester" }
    }
    public var summary: String {
        switch self { case .cableTester: "Find out what a USB-C cable can do" }
    }
    public var symbol: String {
        switch self { case .cableTester: "cable.connector" }
    }
}
