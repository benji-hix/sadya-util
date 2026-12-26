import Foundation
import WakeCore

/// Says what a `WakeReport` means. Nothing here may claim the computer woke,
/// because Wake-on-LAN never gets a reply.
struct WakeText: Equatable {
    enum Device { case mac, iPhone }

    let isGood: Bool
    let message: String

    init(_ report: WakeReport, on device: Device) {
        let settings = device == .mac ? "System Settings" : "Settings"
        let permission = "check that Sadya Util is on in \(settings) > Privacy & Security > Local Network"
        let give = "Give the computer a minute to start. It doesn't send a reply, so Sadya Util can't tell whether it woke."

        switch (report.broadcast, report.direct) {
        case (.sent, _) where report.isAddressNearby == false:
            self.init(false, "Sent, but the computer's IP address isn't on a network this \(device.name) is joined to, so it may not arrive. Check the Wi-Fi network and the address.")
        case (.sent, _):
            self.init(true, "Sent to your whole network. \(give)")
        case (_, .sent) where report.isAddressNearby == false:
            self.init(false, "Sent to the IP address, but that address isn't on a network this \(device.name) is joined to, so it may not arrive. Check the Wi-Fi network and the address.")
        case (_, .sent):
            self.init(true, "Sent to the computer's IP address only, which may not work if it has been asleep for a while. \(give)")
        case (nil, _):
            self.init(false, "Not sent. Join the same network as the computer, then try again.")
        case (.failed(let code), nil) where device == .iPhone:
            self.init(false, "Not sent. This iPhone couldn't send to the whole network, which needs Apple's approval for the app. Add the computer's IP address and try again. Also \(permission). If you just allowed it, try again. (Error \(code))")
        case (.failed(let code), nil):
            self.init(false, "Not sent. Please \(permission), then try again. (Error \(code))")
        case (.failed, .failed(let code)):
            self.init(false, "Not sent. Please \(permission), and that the IP address is right. The computer may also have been off too long for its IP address to work. (Error \(code))")
        }
    }

    private init(_ isGood: Bool, _ message: String) {
        self.isGood = isGood
        self.message = message
    }
}

extension WakeText.Device {
    #if os(macOS)
    static let current = Self.mac
    #else
    static let current = Self.iPhone
    #endif

    var name: String { self == .mac ? "Mac" : "iPhone" }
}
