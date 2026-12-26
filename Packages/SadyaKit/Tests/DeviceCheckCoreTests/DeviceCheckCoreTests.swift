import CoreGraphics
import Testing
@testable import DeviceCheckCore

struct CheckSheetTests {
    @Test func foldingPhoneChecksBothScreensAndTheHinge() {
        let items = CheckItem.iPhone(hasHinge: true)
        #expect(items.contains(.screen(.inner)) && items.contains(.touch(.outer)) && items.contains(.hinge))
        #expect(CheckItem.touch(.outer).title == "Outer touch")
        #expect(!CheckItem.iPhone(hasHinge: false).contains(.hinge))
        #expect(CheckItem.screen(.only).title == "Screen colors")
    }

    @Test func nextSkipsWhatIsDone() {
        var sheet = CheckSheet(items: [.loudspeaker, .earpiece, .motion])
        sheet.record(.init(.passed, .judged), for: .earpiece)
        #expect(sheet.next() == .loudspeaker)
        #expect(sheet.next(after: .loudspeaker) == .motion)
        #expect(sheet.next(after: .motion) == nil)
    }

    @Test func changingTheListKeepsMatchingResults() {
        var sheet = CheckSheet(items: CheckItem.iPhone(hasHinge: false))
        sheet.record(.init(.passed, .judged), for: .loudspeaker)
        sheet.record(.init(.passed, .judged), for: .screen(.only))
        sheet.setItems(CheckItem.iPhone(hasHinge: true))
        #expect(sheet.results.keys.elementsEqual([.loudspeaker]))
        sheet.record(.init(.passed, .judged), for: .leftSpeaker)
        #expect(sheet.results[.leftSpeaker] == nil)
    }

    @Test func unpluggedDisplayKeepsItsResult() {
        var sheet = CheckSheet(items: CheckItem.mac(displays: [.builtIn, .external(1), .external(2)], hasSpeaker: true, hasMicrophone: true))
        sheet.record(.init(.problem, .judged), for: .screen(.external(1)))
        let left = CheckItem.mac(displays: [.builtIn, .external(2)], hasSpeaker: true, hasMicrophone: true)
        sheet.setItems(left, keepingFinished: true)
        #expect(sheet.results[.screen(.external(1))]?.outcome == .problem)
        #expect(sheet.items.prefix(3).elementsEqual([.screen(.builtIn), .screen(.external(2)), .screen(.external(1))]))
        #expect(sheet.next(after: .screen(.external(2))) == .leftSpeaker)
    }

    @Test func theCheckInProgressStaysWhenItsDisplayGoes() {
        var sheet = CheckSheet(items: [.screen(.external(1)), .microphones])
        sheet.setItems([.microphones], keepingFinished: true, active: .screen(.external(1)))
        sheet.record(.init(.problem, .judged), for: .screen(.external(1)))
        #expect(sheet.results.count == 1)
        // Clearing, then listing what's connected, drops it.
        sheet.clear()
        sheet.setItems([.microphones])
        #expect(sheet.items == [.microphones])
    }

    @Test func desktopMacsGetOnlyWhatTheyHave() {
        #expect(CheckItem.mac(displays: [.external(1)], hasSpeaker: true, hasMicrophone: false) == [.screen(.external(1)), .loudspeaker])
        #expect(CheckItem.mac(displays: [], hasSpeaker: false, hasMicrophone: false).isEmpty)
    }

    @Test func reportNeverCallsAnUncheckedItemPassed() {
        var sheet = CheckSheet(items: [.loudspeaker, .motion, .barometer])
        sheet.record(.init(.passed, .judged), for: .loudspeaker)
        sheet.record(.init(.problem, .measured, "Gyroscope didn't respond."), for: .motion)
        let report = sheet.report(device: "iPhone", system: "iOS 27", date: "today")
        #expect(report.contains("1 passed, 1 with a problem, 1 not checked."))
        #expect(report.contains("- Movement sensors: Problem, measured. Gyroscope didn't respond."))
        #expect(report.contains("- Air pressure sensor: not checked"))
        #expect(report.contains("Not covered: battery health"))
    }
}

struct TouchGridTests {
    @Test func everyCellCanBeReachedAndEdgesCount() {
        var grid = TouchGrid(size: CGSize(width: 393, height: 852))
        for index in 0..<grid.count {
            #expect(!grid.isComplete)
            let rect = grid.rect(index)
            grid.touch(CGPoint(x: rect.midX, y: rect.midY))
        }
        #expect(grid.isComplete)
        var edge = TouchGrid(size: CGSize(width: 100, height: 100))
        edge.touch(CGPoint(x: 100, y: 100))
        #expect(edge.touched == [edge.count - 1])
    }

    @Test func aSkippedStripStaysMissingAndOutsideIsIgnored() {
        var grid = TouchGrid(size: CGSize(width: 440, height: 44))
        grid.touch(CGPoint(x: 5, y: 5))
        grid.touch(CGPoint(x: 435, y: 5))
        grid.touch(CGPoint(x: -1, y: 5))
        grid.touch(CGPoint(x: 5, y: 60))
        #expect(grid.missing == 8)
    }

    @Test func anEmptyAreaDoesNotCrash() {
        var grid = TouchGrid(size: .zero)
        grid.touch(.zero)
        #expect(!grid.isComplete)
    }
}

struct TestToneTests {
    @Test(arguments: [nil, 0, 0.5, 0.51, 1] as [Float?])
    func neverLouderThanTheLimit(volume: Float?) {
        for target in [TestTone.Target.loudspeaker, .earpiece] {
            let peak = TestTone(target, volume: volume).samples(rate: 48000).map(abs).max()!
            #expect(peak <= TestTone.loudest)
            #expect(peak > 0)
        }
    }

    @Test func quieterAtHighOrUnknownVolumeAndInTheEarpiece() {
        let normal = TestTone(.loudspeaker, volume: 0.4).amplitude
        #expect(TestTone(.loudspeaker, volume: 0.9).amplitude < normal)
        #expect(TestTone(.loudspeaker, volume: nil).amplitude < normal)
        #expect(TestTone(.earpiece, volume: 0.4).amplitude < normal)
    }

    @Test func startsAndEndsSilentAndStaysShort() {
        let samples = TestTone(.loudspeaker, volume: 0.4).samples(rate: 44100)
        #expect(samples.count == 132_300)
        #expect(abs(samples[0]) < 0.001 && abs(samples.last!) < 0.001)
        #expect(samples.prefix(100).allSatisfy { abs($0) < 0.01 })
    }
}

struct JudgeTests {
    func microphone(_ levels: [Float]) -> MicrophoneJudge {
        var judge = MicrophoneJudge()
        levels.forEach { judge.add($0) }
        return judge
    }

    @Test func microphoneNeedsAVoiceAboveTheRoom() {
        let room = [Float](repeating: -65, count: 20)
        #expect(!microphone(room).heard)
        #expect(microphone(room + [-30, -28, -32, -30]).heard)
        #expect(!microphone(room + [-30]).heard)
        // A steady hum is loud, but isn't a voice.
        #expect(!microphone([Float](repeating: -25, count: 40)).heard)
        // Nor is steady noise after a quiet start.
        #expect(!microphone([-80, -80, -90] + [Float](repeating: -50, count: 40)).heard)
        #expect(!microphone([-80] + [Float](repeating: -50, count: 7)).heard)
    }

    @Test func deadMicrophoneHasNoSignal() {
        let dead = microphone([Float](repeating: -160, count: 40))
        #expect(!dead.hasSignal && !dead.heard)
        #expect(microphone([-160, -160, -160, -80]).hasSignal)
    }

    @Test func decibels() {
        let full = [Float](repeating: 1, count: 8), none = [Float](repeating: 0, count: 8)
        #expect(full.withUnsafeBufferPointer(MicrophoneJudge.decibels) == 0)
        #expect(none.withUnsafeBufferPointer(MicrophoneJudge.decibels) == -160)
    }

    @Test func everyAxisHasToMove() {
        var judge = AxisJudge(.accelerometer)
        #expect(judge.progress == 0)
        judge.add(-1, -1, 0)
        judge.add(1, 1, 0)
        #expect(!judge.passed)
        judge.add(0, 0, 1)
        #expect(judge.passed)
        judge.add(.nan, .infinity, 0)
        #expect(judge.passed)
    }

    @Test func pressureHasToBeBelievable() {
        var judge = PressureJudge()
        judge.add(101); judge.add(101)
        #expect(judge.passed == nil)
        judge.add(101)
        #expect(judge.passed == true)
        judge.add(0)
        #expect(judge.passed == false)
    }

    @Test func stuckProximitySensorFails() {
        var stuck = CoverJudge()
        for _ in 0..<5 { stuck.add(isCovered: true) }
        #expect(!stuck.passed)
        // Covered from the start doesn't count until it has been clear.
        stuck.add(isCovered: false)
        #expect(!stuck.passed)
        stuck.add(isCovered: true); stuck.add(isCovered: false)
        #expect(stuck.passed)
    }

    @Test func hingeNeedsBothEnds() {
        var judge = HingeJudge()
        judge.add(isClosed: false, isFullyOpen: true)
        judge.add(isClosed: false, isFullyOpen: false)
        #expect(!judge.passed)
        judge.add(isClosed: true, isFullyOpen: false)
        #expect(judge.passed)
    }
}
