/// One tool inside Sadya Util. To add a tool, add a case here and give each
/// app a screen for it in its `UtilityScreen` switch.
public enum Utility: String, CaseIterable, Identifiable, Sendable {
    case cableTester
    case stayAwake
    #if os(iOS)
    /// Macs have no NFC reader, so this one is on the iPhone only.
    case nfcTags
    #endif

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cableTester: "Cable Tester"
        case .stayAwake: "Stay Awake"
        #if os(iOS)
        case .nfcTags: "NFC Tags"
        #endif
        }
    }
    public var summary: String {
        switch self {
        case .cableTester: "Find out what a USB-C cable can do"
        case .stayAwake: "Keep an iPhone's screen on while you develop"
        #if os(iOS)
        case .nfcTags: "Label cables and devices with tags you can scan"
        #endif
        }
    }
    public var symbol: String {
        switch self {
        case .cableTester: "cable.connector"
        case .stayAwake: "sun.max"
        #if os(iOS)
        case .nfcTags: "tag"
        #endif
        }
    }
}
