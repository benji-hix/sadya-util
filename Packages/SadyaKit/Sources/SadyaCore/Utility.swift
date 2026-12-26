/// One tool inside Sadya Util. To add a tool, add a case here and give each
/// app a screen for it in its `UtilityScreen` switch.
public enum Utility: String, CaseIterable, Identifiable, Sendable {
    case cableTester
    case stayAwake
    case deviceCheck

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cableTester: "Cable Tester"
        case .stayAwake: "Stay Awake"
        case .deviceCheck: "Device Check"
        }
    }
    public var summary: String {
        switch self {
        case .cableTester: "Find out what a USB-C cable can do"
        case .stayAwake: "Keep an iPhone's screen on while you develop"
        case .deviceCheck: "Check the screen, sound and sensors of a device"
        }
    }
    public var symbol: String {
        switch self {
        case .cableTester: "cable.connector"
        case .stayAwake: "sun.max"
        case .deviceCheck: "checklist"
        }
    }
}
