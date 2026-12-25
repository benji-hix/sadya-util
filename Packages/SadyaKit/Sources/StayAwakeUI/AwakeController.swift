#if os(iOS)
import Observation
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

    /// Screens holding the display on. The idle timer belongs to the whole
    /// app, so one window closing must not switch it off for another.
    @ObservationIgnored private static var holders: Set<ObjectIdentifier> = []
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

    /// Other tools use the same switch, so this repeats "on" at every refresh
    /// but only says "off" when it was the one holding the screen.
    private func apply() {
        let id = ObjectIdentifier(self)
        if isOnScreen, session.state == .awake {
            Self.holders.insert(id)
            UIApplication.shared.isIdleTimerDisabled = true
        } else if Self.holders.remove(id) != nil, Self.holders.isEmpty {
            UIApplication.shared.isIdleTimerDisabled = false
        }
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
