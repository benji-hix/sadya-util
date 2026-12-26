import CableCore
import Foundation
import Testing
@testable import TagCore

private func cable(_ name: String = "Black braided, 1 m") -> CableRecord {
    var port = PortSnapshot(portNumber: 1, connected: true)
    port.active = [.cc, .usb2]
    port.device = .init(name: "iPhone", linkBitsPerSecond: 480e6, deviceLimitBitsPerSecond: 10e9)
    return CableRecord(name: name, testedAt: Date(timeIntervalSince1970: 1_798_000_000.6), assessment: .init(port: port))
}

private func tag(_ records: [TagRecord] = [], capacity: Int = 492, writable: Bool = true) -> TagContents {
    TagContents(records: records, capacity: capacity, isWritable: writable)
}

@Test(arguments: [true, false]) func noteSurvivesTheTag(includingText: Bool) {
    var note = TagNote(cable())
    note.details = "Desk drawer / café"
    #expect(tag(note.records(includingText: includingText)).meaning == .note(note))
}

@Test func deviceNoteHasNoTest() {
    let note = TagNote(kind: .device, name: " Router \n", details: "")
    #expect(note.name == "Router")
    #expect(tag(note.records(includingText: true)).meaning == .note(note))
}

@Test func sizeMatchesTheNDEFLayout() {
    // Header, type length, payload length, "T", language and text.
    #expect(TagRecord.text("hi").size == 1 + 1 + 1 + 1 + 5)
    #expect(TagRecord.text(String(repeating: "a", count: 252)).size == 1 + 1 + 1 + 1 + 255)
    #expect(TagRecord.text(String(repeating: "a", count: 253)).size == 1 + 1 + 4 + 1 + 256)
}

@Test func smallTagsGetTheShortVersion() throws {
    let note = TagNote(kind: .device, name: "Router in the hall", details: "Bought 2024")
    #expect(try #require(note.records(fitting: 492)).count == 2)
    #expect(try #require(note.records(fitting: note.smallestSize)).count == 1)
    #expect(note.records(fitting: note.smallestSize - 1) == nil)
}

/// NTAG213, the smallest common tag, holds a message of about 137 bytes.
@Test func usualCableFitsTheSmallestCommonTag() {
    #expect(TagNote(cable()).smallestSize <= 137)
}

@Test func blankTagsAreWrittenWithoutAsking() {
    let note = TagNote(cable())
    let empty = TagRecord(format: 0, type: Data(), payload: Data())
    #expect(TagWrite.decide(note, on: tag(), replacing: nil) == .write(note.records(includingText: true)))
    #expect(TagWrite.decide(note, on: tag([empty]), replacing: nil) == .write(note.records(includingText: true)))
}

@Test func usedTagsNeedAgreementForThatContent() {
    let note = TagNote(cable())
    let old = tag([.text("Something else")])
    #expect(TagWrite.decide(note, on: old, replacing: nil) == .askFirst)
    #expect(TagWrite.decide(note, on: old, replacing: tag([.text("A different tag")])) == .askFirst)
    #expect(TagWrite.decide(note, on: old, replacing: old) == .write(note.records(includingText: true)))
}

@Test func readOnlyAndSmallTagsAreRefused() {
    let note = TagNote(cable())
    #expect(TagWrite.decide(note, on: tag(writable: false), replacing: nil) == .readOnly)
    #expect(TagWrite.decide(note, on: tag(capacity: 40), replacing: nil) == .tooSmall(needed: note.smallestSize, capacity: 40))
}

@Test func otherContentIsDescribed() {
    let link = TagRecord(format: 1, type: Data("U".utf8), payload: Data([4]) + Data("example.com".utf8))
    #expect(tag([link, .text("Hello")]).meaning == .foreign(["Link: https://example.com", "Text: Hello"]))
    let odd = TagRecord(format: 1, type: Data("T".utf8), payload: Data())
    #expect(tag([odd]).meaning == .foreign(["T, 0 bytes"]))
}

@Test func newerAndDamagedNotesAreNotGuessedAt() {
    func ours(_ bytes: Data) -> TagContents { tag([TagRecord(format: 4, type: TagNote.type, payload: bytes)]) }
    #expect(ours(Data([2, 9, 9])).meaning == .newer)
    let whole = TagNote(cable()).records(includingText: false)[0].payload
    // Ends exactly after the details, so it is a complete note without a test.
    let withoutTest = 1 + 1 + 2 + "Black braided, 1 m".utf8.count + 2
    for length in 0..<whole.count where length != withoutTest {
        guard case .foreign = ours(whole.prefix(length)).meaning else {
            Issue.record("trusted a note cut to \(length) bytes"); continue
        }
    }
}

/// Tags already written must stay readable, so this layout can't change.
@Test func layoutIsFixed() {
    let note = TagNote(kind: .device, name: "Hub", details: "x")
    #expect(note.records(includingText: false)[0].payload == Data([1, 2, 0, 3, 0x48, 0x75, 0x62, 0, 1, 0x78]))
}

@Test func hugeTextIsRefusedNotCrashed() {
    let note = TagNote(kind: .other, name: String(repeating: "a", count: 70_000))
    #expect(note.records(fitting: 8_000) == nil)
}

@Test func textCopyUsesTheLocalDay() throws {
    let record = CableRecord(name: "A", testedAt: Date(timeIntervalSince1970: 1_798_000_000), assessment: cable().assessment)
    #expect(TagNote(record).plainText(in: try #require(TimeZone(identifier: "America/Los_Angeles"))).contains("tested 2026-12-22"))
    #expect(TagNote(record).plainText(in: .gmt).contains("tested 2026-12-23"))
}

@Test func unreadableTagsCanBeReplacedAfterAsking() {
    let note = TagNote(cable())
    let broken = TagContents(records: [], capacity: 492, isWritable: true, isUnreadable: true)
    #expect(broken.meaning == .unreadable)
    #expect(TagWrite.decide(note, on: broken, replacing: nil) == .askFirst)
    #expect(TagWrite.decide(note, on: broken, replacing: tag()) == .askFirst)
    #expect(TagWrite.decide(note, on: broken, replacing: broken) == .write(note.records(includingText: true)))
}

@Test func otherRecordsBesideANoteAreReported() {
    let note = TagNote(cable())
    #expect(tag(note.records(includingText: true)).others.isEmpty)
    #expect(tag(note.records(includingText: true) + [.text("Mine")]).others == ["Text: Mine"])
    #expect(tag([.text("Mine")] + note.records(includingText: false)).others == ["Text: Mine"])
}

@Test func textThatOnlyStartsLikeTheNoteIsNotOurs() {
    let note = TagNote(kind: .device, name: "Router")
    #expect(tag(note.records(includingText: false) + [.text("Router admin page")]).others == ["Text: Router admin page"])
}

@Test func textCopyIsKnownInAnyTimeZone() throws {
    let note = TagNote(cable())
    for name in ["Pacific/Kiritimati", "America/Los_Angeles", "Pacific/Pago_Pago"] {
        #expect(note.isTextCopy(.text(note.plainText(in: try #require(TimeZone(identifier: name))))))
    }
}

@Test func dataBesideANewerNoteIsReported() {
    let newer = TagRecord(format: 4, type: TagNote.type, payload: Data([2]))
    #expect(tag([newer, .text("Mine")]).others == ["Text: Mine"])
}
