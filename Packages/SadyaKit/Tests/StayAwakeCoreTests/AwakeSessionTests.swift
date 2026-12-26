import Foundation
import Testing
@testable import StayAwakeCore

struct AwakeSessionTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let fine = PhoneConditions(batteryLevel: 0.8, isPluggedIn: true, isHot: false)

    func running(_ limit: AwakeLimit = .fourHours) -> AwakeSession {
        var session = AwakeSession()
        session.start(limit: limit, now: start, conditions: fine)
        return session
    }

    @Test func startsOffAndStaysOff() {
        var session = AwakeSession()
        session.update(now: start, conditions: fine)
        #expect(session.state == .off)
    }

    @Test func endsExactlyAtTheLimitAndDoesNotRestart() {
        var session = running(.oneHour)
        session.update(now: start + 3599, conditions: fine)
        #expect(session.state == .awake)
        session.update(now: start + 3600, conditions: fine)
        #expect(session.state == .finished)
        session.update(now: start + 3601, conditions: fine)
        #expect(session.state == .finished)
        #expect(!session.isOn)
    }

    @Test func untilStoppedHasNoEnd() {
        var session = running(.untilStopped)
        session.update(now: start + 30 * 86400, conditions: fine)
        #expect(session.state == .awake)
        session.stop()
        #expect(session.state == .off)
    }

    @Test func heatPausesEvenWhenPluggedInThenResumes() {
        var session = running()
        session.update(now: start + 1, conditions: .init(batteryLevel: 1, isPluggedIn: true, isHot: true))
        #expect(session.state == .paused(.hot))
        session.update(now: start + 2, conditions: fine)
        #expect(session.state == .awake)
    }

    @Test func lowBatteryPausesOnlyWhenUnplugged() {
        var session = running()
        session.update(now: start + 1, conditions: .init(batteryLevel: 0.2, isPluggedIn: false, isHot: false))
        #expect(session.state == .paused(.lowBattery))
        session.update(now: start + 2, conditions: .init(batteryLevel: 0.2, isPluggedIn: true, isHot: false))
        #expect(session.state == .awake)
        session.update(now: start + 3, conditions: .init(batteryLevel: nil, isPluggedIn: false, isHot: false))
        #expect(session.state == .awake)
    }

    @Test func limitStillCountsWhilePaused() {
        var session = running(.oneHour)
        let hot = PhoneConditions(batteryLevel: 1, isPluggedIn: true, isHot: true)
        session.update(now: start + 10, conditions: hot)
        session.update(now: start + 3600, conditions: hot)
        #expect(session.state == .finished)
    }

    @Test func startingWhileHotDoesNotHoldTheScreen() {
        var session = AwakeSession()
        session.start(limit: .oneHour, now: start, conditions: .init(batteryLevel: 1, isPluggedIn: true, isHot: true))
        #expect(session.state == .paused(.hot))
    }
}
