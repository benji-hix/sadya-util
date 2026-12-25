import Foundation
import Testing
@testable import CableCore

private func port(_ t: Set<PortSnapshot.Transport>) -> PortSnapshot {
    var p = PortSnapshot(portNumber: 1, connected: true); p.active = t; return p
}
private func value(_ a: CableAssessment, _ k: Finding.Kind) -> Finding? { a.findings.first { $0.kind == k } }
private func duo(_ link: Double) -> PortSnapshot.Device { .init(name: "iPhone Duo", linkBitsPerSecond: link, deviceLimitBitsPerSecond: 10e9) }

@Suite struct MarkerTests {
    @Test func passive240W40G() throws {
        let cable: UInt32 = 0b011 | 0b10 << 5 | 0b11 << 9 | 1 << 17
        let m = try #require(CableMarker(vdos: [3 << 27 | 0x05AC, 0, 0, cable]))
        #expect(m.speed == .gen3 && m.amps == 5 && m.maxWatts == 240 && m.construction == .passive && m.vendorID == 0x05AC)
    }
    @Test func fiveAmpsWithoutExtendedPowerIs100W() {
        #expect(CableMarker(vdos: [4 << 27, 0, 0, 0b10 << 5])?.maxWatts == 100)
    }
    @Test func reservedValuesAreUnknown() {
        let m = CableMarker(vdos: [3 << 27, 0, 0, 0b111])
        #expect(m != nil && m?.speed == nil && m?.maxWatts == nil)
    }
    @Test func nonCablesAndShortRepliesAreRejected() {
        #expect(CableMarker(vdos: [2 << 27, 0, 0, 0]) == nil)
        #expect(CableMarker(vdos: [3 << 27, 0, 0]) == nil)
    }
}

@Suite struct AssessmentTests {
    @Test func looseCable() {
        let a = CableAssessment(port: PortSnapshot(portNumber: 1, connected: false))
        #expect(a.evidence == .unknown && a.findings.isEmpty && a.advice != nil)
    }
    /// The real case seen on the development Mac: a 94 W charger whose cable chip lists no contents.
    @Test func chargerOnly() {
        var p = port([.cc]); p.marker = .presentButUnread; p.charger = .init(name: "96W", volts: 20, amps: 4.7)
        let a = CableAssessment(port: p)
        #expect(a.headline == "Speed unknown")
        #expect(value(a, .power)?.value == "At least 100 W" && value(a, .power)?.evidence == .inferred)
        #expect(value(a, .video)?.evidence == .unknown)
        #expect(value(a, .marker)?.evidence == .unknown)
    }
    @Test func fastPhoneOnSlowCableIsInferredNotRead() {
        var p = port([.cc, .usb2]); p.device = duo(480e6)
        let a = CableAssessment(port: p)
        #expect(a.evidence == .inferred && a.headline.contains("Probably") && a.advice != nil)
        #expect(value(a, .video)?.value == "Probably not")
    }
    @Test func unknownDeviceAtUSB2ProvesOnlyAMinimum() {
        let a = CableAssessment(port: port([.cc, .usb2]))
        #expect(a.headline == "At least 480 Mb/s")
        #expect(value(a, .video)?.evidence == .unknown)
    }
    /// Seen for real with a watch charger.
    @Test func slowDeviceProvesOnlyItsOwnSpeed() {
        var p = port([.cc, .usb2]); p.device = .init(name: "USB device", linkBitsPerSecond: 12e6, deviceLimitBitsPerSecond: nil)
        #expect(CableAssessment(port: p).headline == "At least 12 Mb/s")
    }
    @Test func tenGigabitLinkIsAMinimum() {
        var p = port([.cc, .usb2, .usb3]); p.usb3Generation = 2; p.device = duo(10e9)
        let a = CableAssessment(port: p, measurement: .init(toPhoneBitsPerSecond: 3e9, fromPhoneBitsPerSecond: 4.2e9))
        #expect(a.headline == "At least 10 Gb/s" && a.evidence == .read)
        #expect(value(a, .measuredSpeed)?.value == "4.2 Gb/s")
        #expect(value(a, .thunderbolt)?.evidence == .unknown)
    }
    @Test func slowTestNeverLowersTheResult() {
        var p = port([.usb3]); p.usb3Generation = 2
        #expect(CableAssessment(port: p, measurement: .init(toPhoneBitsPerSecond: 1e8, fromPhoneBitsPerSecond: 1e8)).headline == "At least 10 Gb/s")
    }
}

@Suite struct WireTests {
    @Test func headerRoundTrip() throws {
        let h = try Wire.parseHeader(Wire.header(.data, length: 65536))
        #expect(h.kind == .data && h.length == 65536)
    }
    @Test func rejectsHugeAndUnknown() {
        #expect(throws: Wire.WireError.tooLarge) { try Wire.parseHeader(Wire.header(.data, length: 1 << 21)) }
        #expect(throws: Wire.WireError.badHeader) { try Wire.parseHeader(Data([99, 0, 0, 0, 0])) }
    }
    @Test func requestIsCapped() {
        #expect(Wire.TestRequest(seconds: 9999).safeSeconds == Wire.maxSeconds)
        #expect(Wire.TestRequest(seconds: .nan).safeSeconds == 0.1)
    }
}
