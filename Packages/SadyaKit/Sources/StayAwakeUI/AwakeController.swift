#if os(iOS)
import Observation
import SadyaCore
import StayAwakeCore
import UIKit

/// Applies an `AwakeSession` to the iPhone through the public idle timer
/// switch, which iOS honours only while the app is on screen.
@MainActor @Observable
final class AwakeController {
    private(set) var session = AwakeSession()
    private(set) var isLowPowerMode = false
    var limit: AwakeLimit = .fourHours {
        didSet { if session.isOn, limit != oldValue { start() } }
    }

    @ObservationIgnored private var isOnScreen = false

    func start() {
        session.start(limit: limit, now: .now, conditions: readConditions())
        apply()
    }

    func stop() {
        session.stop()
        apply()
    }

    func refresh() {
        session.update(now: .now, conditions: readConditions())
        apply()
    }

    func sceneChanged(isOnScreen: Bool) {
        self.isOnScreen = isOnScreen
        refresh()
    }

    /// Leaving the tool always gives the idle timer back.
    func close() {
        isOnScreen = false
        stop()
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    private func apply() {
        ScreenHold.shared.set(isOnScreen && session.state == .awake, for: self)
    }

    private func readConditions() -> PhoneConditions {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let info = ProcessInfo.processInfo
        isLowPowerMode = info.isLowPowerModeEnabled
        return PhoneConditions(
            batteryLevel: device.batteryLevel < 0 ? nil : Double(device.batteryLevel),
            isPluggedIn: device.batteryState == .charging || device.batteryState == .full,
            isHot: info.thermalState == .serious || info.thermalState == .critical
        )
    }
}
#endif
