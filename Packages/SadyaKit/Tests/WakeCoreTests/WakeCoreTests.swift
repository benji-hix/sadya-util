import Foundation
import Testing
@testable import WakeCore

// Addresses here are the ones reserved for documentation.
private let mac = MACAddress("00:00:5E:00:53:01")!
private let home = JoinedNetwork(interface: 4, address: IPv4Address("192.0.2.10")!, mask: 0xFFFF_FF00)

@Test(arguments: ["00:00:5e:00:53:01", "00-00-5E-00-53-01", "0000.5e00.5301", "00005E005301", "0:0:5e:0:53:1", " 00:00:5E:00:53:01\n"])
func readsUsualSpellings(_ text: String) {
    #expect(MACAddress(text)?.description == "00:00:5E:00:53:01")
}

@Test(arguments: ["", "00:00:5E:00:53", "00:00:5E:00:53:01:02", "00:00:5E:00:53:0G", "00:00-5E:00:53:01", "0:00005E00530",
                  "00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "01:00:5E:00:53:01", "::::::", "+0:00:5E:00:53:01", "００:00:5E:00:53:01"])
func refusesWhatIsNotOneAdapter(_ text: String) {
    #expect(MACAddress(text) == nil)
}

@Test func packetIsSixFFThenSixteenAddresses() {
    let packet = mac.magicPacket
    #expect(packet.count == 102)
    #expect(packet.prefix(6).allSatisfy { $0 == 0xFF })
    for n in 0..<16 { #expect(Array(packet[(6 + n * 6)..<(12 + n * 6)]) == mac.bytes) }
}

@Test func readsComputerAddresses() {
    #expect(IPv4Address(" 192.0.2.7 ")?.description == "192.0.2.7")
    for text in ["", "192.0.2", "192.0.2.256", "0.0.0.0", "127.0.0.1", "224.0.0.1", "255.255.255.255", "example.com", "2001:db8::1"] {
        #expect(IPv4Address(text) == nil, "\(text)")
    }
}

@Test func networkKnowsItsBroadcastAndMembers() {
    let wide = JoinedNetwork(interface: 1, address: IPv4Address("198.51.100.9")!, mask: 0xFFFF_FE00)
    #expect(home.broadcast.description == "192.0.2.255")
    #expect(wide.broadcast.description == "198.51.101.255")
    #expect(home.contains(IPv4Address("192.0.2.200")!))
    #expect(!home.contains(IPv4Address("192.0.3.1")!))
}

@Test func savedComputerSurvivesEncoding() throws {
    let computer = WakeComputer(name: "  ", mac: mac, address: IPv4Address("192.0.2.7"))
    #expect(computer.name == "Unnamed computer")
    #expect(try JSONDecoder().decode(WakeComputer.self, from: JSONEncoder().encode(computer)) == computer)
}

/// Remembers sends, and answers each with the next scripted outcome.
private final class Wire: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [(to: String, interface: UInt32)] = []
    var log: [(to: String, interface: UInt32)] { lock.withLock { sent } }
    func record(_ to: IPv4Address, _ interface: UInt32) -> Int {
        lock.withLock { sent.append((to.description, interface)); return sent.count }
    }
}

private func makeSender(_ networks: [JoinedNetwork], tries: Int = 1, patient: Int = 1, _ answer: @escaping @Sendable (IPv4Address, Int) -> SendOutcome) -> (WakeSender, Wire) {
    let wire = Wire()
    var sender = WakeSender()
    sender.networks = { networks }
    sender.tries = tries
    sender.patientTries = patient
    sender.pause = .zero
    sender.send = { _, to, interface in answer(to, wire.record(to, interface)) }
    return (sender, wire)
}

@Test func sendsOnEveryNetworkAndStraightToTheAddress() async throws {
    let other = JoinedNetwork(interface: 7, address: IPv4Address("198.51.100.9")!, mask: 0xFFFF_FF00)
    let (sender, wire) = makeSender([home, other]) { _, _ in .sent }
    let report = try await sender.wake(mac, at: IPv4Address("192.0.2.7"))
    #expect(report == WakeReport(broadcast: .sent, direct: .sent, isAddressNearby: true))
    #expect(wire.log.map(\.to) == ["192.0.2.255", "198.51.100.255", "192.0.2.7"])
    #expect(wire.log.map(\.interface) == [4, 7, 4])
}

@Test func reportsEachWaySeparately() async throws {
    let (sender, _) = makeSender([home]) { to, _ in to == home.broadcast ? .failed(EACCES) : .sent }
    let report = try await sender.wake(mac, at: IPv4Address("203.0.113.5"))
    #expect(report == WakeReport(broadcast: .failed(EACCES), direct: .sent, isAddressNearby: false))
    #expect(report.wasSent)
}

@Test func keepsTryingWhileTheQuestionIsAnswered() async throws {
    let (sender, wire) = makeSender([home], tries: 2, patient: 6) { _, count in count < 5 ? .failed(EHOSTUNREACH) : .sent }
    #expect(try await sender.wake(mac, at: nil).broadcast == .sent)
    #expect(wire.log.count == 6) // four refused, then the usual two
}

@Test func oneBroadcastThatGotOutCounts() async throws {
    let (sender, _) = makeSender([home], tries: 3) { _, count in count == 1 ? .sent : .failed(ENETDOWN) }
    #expect(try await sender.wake(mac, at: nil).broadcast == .sent)
}

/// The system accepts packets at first, says nobody is there, then accepts them again.
@Test func hostDownIsRemembered() async throws {
    let (sender, wire) = makeSender([home], tries: 2, patient: 6) { to, _ in
        to == home.broadcast ? .failed(EACCES) : .sent
    }
    #expect(try await sender.wake(mac, at: IPv4Address("192.0.2.7")).direct == .sent)
    #expect(wire.log.count == 14) // seven rounds, because accepted isn't believed at once
    let (late, _) = makeSender([home], tries: 2, patient: 6) { to, count in
        to == home.broadcast ? .failed(EACCES) : count == 6 ? .failed(EHOSTDOWN) : .sent
    }
    #expect(try await late.wake(mac, at: IPv4Address("192.0.2.7")).direct == .failed(EHOSTDOWN))
}

@Test func theComputersOwnNetworkDecides() async throws {
    let other = JoinedNetwork(interface: 7, address: IPv4Address("198.51.100.9")!, mask: 0xFFFF_FF00)
    let (sender, _) = makeSender([other, home]) { to, _ in to == other.broadcast ? .sent : .failed(ENETDOWN) }
    #expect(try await sender.wake(mac, at: IPv4Address("192.0.2.7")).broadcast == .failed(ENETDOWN))
    #expect(try await sender.wake(mac, at: nil).broadcast == .sent)
}

@Test func bridgeAloneIsNotTheWholeNetwork() async throws {
    let bridge = JoinedNetwork(interface: 9, address: IPv4Address("198.51.100.1")!, mask: 0xFFFF_FF00, isBridge: true)
    let (sender, wire) = makeSender([bridge]) { _, _ in .sent }
    #expect(try await sender.wake(mac, at: nil).broadcast == nil)
    #expect(try await sender.wake(mac, at: IPv4Address("198.51.100.7")).broadcast == .sent)
    #expect(!wire.log.isEmpty)
}

@Test func eitherAdapterOnTheSameNetworkCounts() async throws {
    let second = JoinedNetwork(interface: 7, address: IPv4Address("192.0.2.11")!, mask: 0xFFFF_FF00)
    let wire = Wire()
    var (sender, _) = makeSender([home, second]) { _, _ in .sent }
    sender.send = { _, to, interface in _ = wire.record(to, interface); return interface == 7 ? .sent : .failed(ENETDOWN) }
    #expect(try await sender.wake(mac, at: IPv4Address("192.0.2.7")) == WakeReport(broadcast: .sent, direct: .sent, isAddressNearby: true))
}

@Test func packetsBeforeTheRightNetworkJoinedDoNotCount() async throws {
    let other = JoinedNetwork(interface: 7, address: IPv4Address("198.51.100.9")!, mask: 0xFFFF_FF00)
    let rounds = Wire()
    var (sender, _) = makeSender([], tries: 3, patient: 5) { to, _ in to == other.broadcast ? .sent : .failed(ENETDOWN) }
    sender.networks = { rounds.record(home.address, 0) == 1 ? [other] : [other, home] }
    let report = try await sender.wake(mac, at: IPv4Address("192.0.2.7"))
    #expect(report == WakeReport(broadcast: .failed(ENETDOWN), direct: .failed(ENETDOWN), isAddressNearby: true))
}

@Test func neverSendsToTheAddressAwayFromItsNetwork() async throws {
    let rounds = Wire()
    var (sender, wire) = makeSender([], tries: 2, patient: 5) { _, _ in .failed(EHOSTUNREACH) }
    sender.networks = { rounds.record(home.address, 0) == 1 ? [home] : [] }
    #expect(try await !sender.wake(mac, at: IPv4Address("192.0.2.7")).wasSent)
    #expect(wire.log.allSatisfy { $0.interface == 4 })
}

@Test func nothingGoesOutAfterTheTimeLimit() async throws {
    var (sender, wire) = makeSender([home], tries: 50) { _, _ in .sent }
    sender.pause = .milliseconds(20)
    sender.timeLimit = .milliseconds(1)
    #expect(try await sender.wake(mac, at: nil).wasSent)
    #expect(wire.log.count == 1)
}

@Test func noNetworkSendsNothingAndGivesUpEarly() async throws {
    let (sender, wire) = makeSender([], patient: 1000) { _, _ in .sent }
    let report = try await sender.wake(mac, at: nil)
    #expect(report == WakeReport(broadcast: nil, direct: nil, isAddressNearby: nil))
    #expect(!report.wasSent)
    #expect(wire.log.isEmpty)
}

@Test func realSocketDeliversTheExactPacket() throws {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    defer { close(fd) }
    var limit = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    var here = sockaddr_in()
    here.sin_family = sa_family_t(AF_INET)
    here.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let ready = withUnsafeMutablePointer(to: &here) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0 }
    }
    try #require(ready)
    #expect(sendPacket(mac.magicPacket, to: IPv4Address(value: INADDR_LOOPBACK), port: UInt16(bigEndian: here.sin_port), interface: 0) == .sent)
    var buffer = [UInt8](repeating: 0, count: 200)
    let count = recv(fd, &buffer, buffer.count, 0)
    #expect(count == 102)
    #expect(Array(buffer.prefix(max(0, count))) == mac.magicPacket)
}
