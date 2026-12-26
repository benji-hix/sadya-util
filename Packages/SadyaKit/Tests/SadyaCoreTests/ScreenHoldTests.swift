import Testing
@testable import SadyaCore

@MainActor
struct ScreenHoldTests {
    final class Tool {}

    @Test func aToolThatStopsDuringAnotherLeavesNothingOn() {
        var isOn = false
        let hold = ScreenHold { isOn = $0 }
        let stayAwake = Tool(), speedTest = Tool()
        hold.set(true, for: stayAwake)
        hold.set(true, for: speedTest)
        hold.set(false, for: stayAwake)
        #expect(isOn)
        hold.set(false, for: speedTest)
        #expect(!isOn)
    }

    @Test func aFinishedSpeedTestDoesNotEndStayAwake() {
        var isOn = false
        let hold = ScreenHold { isOn = $0 }
        let stayAwake = Tool(), speedTest = Tool()
        hold.set(true, for: speedTest)
        hold.set(true, for: stayAwake)
        hold.set(true, for: stayAwake)
        hold.set(false, for: speedTest)
        #expect(isOn)
        hold.set(false, for: stayAwake)
        #expect(!isOn)
    }
}
