import CableCore
import SwiftUI

/// Sample data for screenshots: `-demo fast|slow|charger|empty|two|testing`.
/// Debug builds only, and always marked on screen.
enum Sample {
    #if DEBUG
    static let name = UserDefaults.standard.string(forKey: "demo")

    static let speed = SpeedMeasurement(toPhoneBitsPerSecond: 3.1e9, fromPhoneBitsPerSecond: 4.2e9)
    static var measurement: SpeedMeasurement? { name == "fast" ? speed : nil }

    static func phonePort(_ number: Int, fast: Bool) -> PortSnapshot {
        var port = PortSnapshot(portNumber: number, connected: true)
        port.active = fast ? [.cc, .usb2, .usb3] : [.cc, .usb2]
        port.usb3Generation = fast ? 2 : nil
        port.device = .init(name: "iPhone Duo", linkBitsPerSecond: fast ? 10e9 : 480e6, deviceLimitBitsPerSecond: 10e9)
        return port
    }
    static func chargerPort(_ number: Int) -> PortSnapshot {
        var port = PortSnapshot(portNumber: number, connected: true)
        port.active = [.cc]
        port.marker = .presentButUnread
        port.charger = .init(name: "96 W charger", volts: 20, amps: 4.7)
        return port
    }
    static var ports: [PortSnapshot] {
        switch name {
        case "slow": [phonePort(1, fast: false)]
        case "charger": [chargerPort(1)]
        case "empty": [PortSnapshot(portNumber: 1, connected: false)]
        case "two": [chargerPort(1), phonePort(2, fast: true)]
        default: [phonePort(1, fast: true)]
        }
    }
    static var hasPhone: Bool { name != "charger" && name != "empty" }
    static var current: CableAssessment? { hasPhone ? ports.last.map { CableAssessment(port: $0, measurement: measurement) } : nil }
    static var records: [CableRecord] {
        guard name != "empty" else { return [] }
        var rated = phonePort(1, fast: true)
        if let marker = CableMarker(vdos: [3 << 27 | 0x05AC, 0, 0, 0b011 | 0b10 << 5 | 0b11 << 9 | 1 << 17]) { rated.marker = .read(marker) }
        let day = Date(timeIntervalSince1970: 1_798_000_000)
        return [
            CableRecord(id: UUID(uuid: (1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), name: "Black braided, 1 m", testedAt: day, assessment: .init(port: rated, measurement: speed)),
            CableRecord(name: "White, came with a charger", testedAt: day - 86_400, assessment: .init(port: phonePort(1, fast: false))),
        ]
    }
    #else
    static let name: String? = nil
    #endif
    static var isOn: Bool { name != nil }
}

extension View {
    @ViewBuilder func sampleBanner() -> some View {
        if Sample.isOn {
            safeAreaInset(edge: .top, spacing: 0) {
                Text("Sample. Not a real cable.")
                    .font(.callout.bold())
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(6)
                    .background(.yellow, ignoresSafeAreaEdges: [])
            }
        } else {
            self
        }
    }
}
