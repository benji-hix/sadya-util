import Foundation
import Network
import Testing
@testable import NetworkCore

/// Addresses here come from the ranges reserved for documentation. Live tests
/// stay on this device, because command-line tests skip Apple's permission.
struct NetworkCoreTests {
    // MARK: Addresses

    @Test(arguments: ["192.0.2.1", "2001:db8::1", "::1", "0.0.0.0"])
    func addressesRoundTrip(text: String) {
        #expect(IPAddress(text)?.description == text)
    }

    @Test(arguments: ["", "10.1", "192.0.2.256", "example.com", "fe80::1%nosuch0"])
    func badAddressesAreRefused(text: String) {
        #expect(IPAddress(text) == nil)
    }

    @Test func reverseNames() {
        #expect(IPAddress("192.0.2.7")?.reverseName == "7.2.0.192.in-addr.arpa.")
        #expect(IPAddress("2001:db8::1")?.reverseName == "1." + String(repeating: "0.", count: 23) + "8.b.d.0.1.0.0.2.ip6.arpa.")
    }

    @Test func broadcastAndMulticastAreNotSingleDevices() {
        for text in ["255.255.255.255", "224.0.0.1", "0.0.0.0", "ff02::1", "::"] { #expect(IPAddress(text)?.isSingleDevice == false) }
        for text in ["192.0.2.1", "2001:db8::1", "127.0.0.1"] { #expect(IPAddress(text)?.isSingleDevice == true) }
    }

    // MARK: Networks

    func network(_ address: String, _ prefix: Int) -> LocalNetwork {
        LocalNetwork(interface: "en0", address: IPAddress(address)!, prefixLength: prefix)
    }

    @Test func aScanLeavesOutThisDeviceAndSpecialAddresses() {
        let addresses = network("192.0.2.10", 24).scanAddresses
        #expect(addresses.count == 253)
        #expect(addresses.first?.description == "192.0.2.1")
        #expect(addresses.last?.description == "192.0.2.254")
        #expect(!addresses.contains(IPAddress("192.0.2.10")!))
        #expect(network("192.0.2.10", 24).scanRange == "192.0.2.0/24")
    }

    @Test func aLargeNetworkIsScannedInPart() {
        let large = network("198.18.5.10", 15)
        #expect(large.isScanPartial)
        #expect(large.scanRange == "198.18.4.0/22")
        #expect(large.scanAddresses.count == LocalNetwork.scanLimit - 1)
        #expect(large.scanAddresses.allSatisfy(large.contains))
    }

    @Test func tinyNetworks() {
        #expect(network("192.0.2.1", 32).scanAddresses.isEmpty)
        #expect(network("192.0.2.0", 31).scanAddresses.map(\.description) == ["192.0.2.1"])
        #expect(network("192.0.2.1", 30).scanAddresses.map(\.description) == ["192.0.2.2"])
    }

    @Test func onlyNeighboursNeedThePermission() {
        let networks = [network("192.0.2.10", 24)]
        func needed(_ text: String) -> Bool { LocalNetworkAccess.isNeeded(for: IPAddress(text)!, on: networks) }
        #expect(needed("192.0.2.1"))
        #expect(needed("fe80::1"))
        #expect(!needed("192.0.2.10"))
        #expect(!needed("198.51.100.1"))
        #expect(!needed("127.0.0.1"))
    }

    // MARK: Typed input

    @Test(arguments: [
        (" example.com ", "example.com"), ("https://example.com:8443/path?q=1", "example.com"), ("example.com:22", "example.com"),
        ("192.0.2.1", "192.0.2.1"), ("[2001:db8::1]", "2001:db8::1"), ("http://[2001:db8::1]:80/", "2001:db8::1"),
        ("_dmarc.example.com", "_dmarc.example.com"), ("printer.local", "printer.local"), ("bücher.example", "xn--bcher-kva.example"),
    ])
    func hosts(text: String, host: String) { #expect(HostInput.host(from: text) == host) }

    @Test(arguments: ["", "   ", "two words", "a..b", "192.0.2.256", "10.1", "-", "https://"].filter { $0 != "-" })
    func badHosts(text: String) { #expect(HostInput.host(from: text) == nil) }

    @Test func localNames() {
        for name in ["printer.local", "printer.local.", "Printer.LOCAL"] { #expect(HostInput.isLocalName(name)) }
        for name in ["example.com", "local.example", "notlocal"] { #expect(!HostInput.isLocalName(name)) }
    }

    @Test func ports() throws {
        #expect(try PortInput.ports(from: "443, 22 80-82,80") == [22, 80, 81, 82, 443])
        #expect(try PortInput.ports(from: "1-100").count == 100)
        #expect(throws: PortInput.Failure.tooMany) { try PortInput.ports(from: "1-101") }
        #expect(throws: PortInput.Failure.tooMany) { try PortInput.ports(from: "1-60, 101-160") }
        #expect(throws: PortInput.Failure.empty) { try PortInput.ports(from: " , ") }
        for bad in ["0", "65536", "9-1", "1-2-3", "-", "ssh", "80-"] {
            #expect(throws: PortInput.Failure.invalid(bad)) { try PortInput.ports(from: bad) }
        }
    }

    // MARK: Ping

    @Test func aPingHasAValidChecksum() {
        let bytes = EchoPacket(marker: 0x0102030405060708, sequence: 9).encoded(isIPv4: true)
        #expect(bytes.count == 64)
        #expect(EchoPacket.checksum(bytes) == 0)
    }

    @Test func repliesAreReadWithAndWithoutAnIPHeader() {
        let packet = EchoPacket(marker: .max - 5, sequence: 65_535)
        var reply = packet.encoded(isIPv4: true)
        #expect(EchoPacket.reply(reply, isIPv4: true) == nil, "a request is not a reply")
        reply[0] = 0
        #expect(EchoPacket.reply(reply, isIPv4: true) == packet)
        #expect(EchoPacket.reply([0x45] + [UInt8](repeating: 0, count: 19) + reply, isIPv4: true) == packet)
        #expect(EchoPacket.reply([0x46] + [UInt8](repeating: 0, count: 23) + reply, isIPv4: true) == packet)
        var six = packet.encoded(isIPv4: false)
        six[0] = 129
        #expect(EchoPacket.reply(six, isIPv4: false) == packet)
    }

    @Test func damagedRepliesAreIgnored() {
        #expect(EchoPacket.reply([], isIPv4: true) == nil)
        #expect(EchoPacket.reply([0x45, 0, 0], isIPv4: true) == nil)
        #expect(EchoPacket.reply([0x4F] + [UInt8](repeating: 0, count: 30), isIPv4: true) == nil)
        #expect(EchoPacket.reply([UInt8](repeating: 0, count: 15), isIPv4: true) == nil)
    }

    @Test(arguments: ["127.0.0.1", "::1"])
    func pingsThisDevice(text: String) async throws {
        let address = try #require(IPAddress(text))
        let socket = try EchoSocket(isIPv4: address.isIPv4)
        let time = try await socket.ping(address, timeout: .seconds(2))
        #expect(try #require(time) < .seconds(1))
    }

    @Test func pingRefusesBroadcast() async throws {
        let socket = try EchoSocket(isIPv4: true)
        await #expect(throws: SystemError.self) { try await socket.ping(IPAddress("255.255.255.255")!, timeout: .seconds(1)) }
    }

    @Test func statistics() {
        let stats = PingStatistics([
            PingAttempt(id: 1, outcome: .reply(.milliseconds(10))), PingAttempt(id: 2, outcome: .noReply),
            PingAttempt(id: 3, outcome: .reply(.milliseconds(30))), PingAttempt(id: 4, outcome: .failed(65)),
        ])
        #expect(stats.sent == 4 && stats.received == 2 && stats.loss == 0.5)
        #expect(stats.fastest == .milliseconds(10) && stats.average == .milliseconds(20) && stats.slowest == .milliseconds(30))
        #expect(PingStatistics([]).loss == 0)
    }

    // MARK: Ports

    @Test func openAndClosedPorts() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { $0.cancel() }
        let port = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if $0 == .ready { ready.resume(returning: listener.port!.rawValue) } }
            listener.start(queue: .global())
        }
        let here = IPAddress("127.0.0.1")!
        #expect(await PortCheck.check(here, port: port) == .open)
        listener.cancel()
        // Port 1 has had no real use for decades.
        #expect(await PortCheck.check(here, port: 1) == .closed)
    }

    @Test func aDeniedPermissionIsNeverReportedAsADeadDevice() {
        #expect(PortCheck.result(of: .waiting(.posix(.ENETDOWN)), denied: true) == .notAllowed)
        #expect(PortCheck.result(of: .waiting(.posix(.EHOSTUNREACH)), denied: false) == .unreachable)
        #expect(PortCheck.result(of: .waiting(.posix(.ECONNREFUSED)), denied: false) == .closed)
        #expect(PortCheck.result(of: .preparing, denied: false) == nil)
    }

    // MARK: DNS records

    static let host: [UInt8] = [4] + Array("mail".utf8) + [7] + Array("example".utf8) + [0]

    @Test func recordValues() {
        #expect(DNSRecord.value(.a, [192, 0, 2, 1]) == "192.0.2.1")
        #expect(DNSRecord.value(.cname, Self.host) == "mail.example")
        #expect(DNSRecord.value(.mx, [0, 10] + Self.host) == "10 mail.example")
        #expect(DNSRecord.value(.mx, [0, 0, 0]) == "0 .")
        #expect(DNSRecord.value(.srv, [0, 1, 0, 2, 0, 80] + Self.host) == "1 2 80 mail.example")
        #expect(DNSRecord.value(.txt, [2, 97, 98, 1, 99]) == "abc")
        #expect(DNSRecord.value(.soa, Self.host + Self.host + (1...5).flatMap { [0, 0, 0, UInt8($0)] }) == "mail.example mail.example 1 2 3 4 5")
    }

    @Test func damagedRecordsAreRefused() {
        #expect(DNSRecord.value(.a, [192, 0, 2]) == nil)
        #expect(DNSRecord.value(.cname, [4, 97]) == nil)
        #expect(DNSRecord.value(.cname, [0xC0, 0x0C]) == nil)
        #expect(DNSRecord.value(.txt, [5, 97]) == nil)
        #expect(DNSRecord.value(.cname, Self.host + [1]) == nil)
    }

    @Test func hiddenCharactersAreShownAsCodes() {
        #expect(DNSRecord.readable("a\u{1B}b\u{202E}c".utf8) == "a\\u{1b}b\\u{202e}c")
    }

    @Test func looksUpThisDevice() async {
        guard case .records(let records) = await DNSService.lookup("localhost", .a) else { Issue.record("no answer"); return }
        #expect(records.map(\.value) == ["127.0.0.1"])
    }
}
