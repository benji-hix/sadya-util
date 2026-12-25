#if os(macOS)
import CableCore
@testable import CableTransport
import Foundation
import Synchronization
import Testing

private let phone = USBPhone(id: 7)

private func client(_ port: UInt16, idle: Double = 15, helloWait: Double = 3) -> PhoneClient {
    PhoneClient(connect: { _ in try Address.loopback(port).connect(idle: 5) }, idle: idle, helloWait: helloWait)
}
private func responder(idle: Double = 15) async -> (PhoneResponder, UInt16) {
    let r = PhoneResponder(model: "iPhone0,0", port: 0, idle: idle)
    await r.start()
    return (r, await r.boundPort)
}
private func raw(_ port: UInt16, idle: Double = 5) throws -> FrameLink {
    FrameLink(socket: try Address.loopback(port).connect(idle: idle), idle: idle)
}
private func greet(_ link: FrameLink) throws {
    try link.send(.hello, json: Wire.Hello(model: "Mac"))
    _ = try link.payload(Wire.Hello.self, length: link.expect(.hello))
}
/// The phone must answer `failure` or hang up, and then serve the next Mac.
private func expectDropped(_ link: FrameLink) throws {
    do { #expect(try link.header().kind == .failure) } catch is SocketError {}
    #expect(throws: SocketError.closed) { try link.header() }
}

// Timed, so one at a time.
@Suite(.serialized) struct TransportTests {
    // MARK: Whole exchange

    @Test func measuresBothWays() async throws {
        let (r, port) = await responder()
        let seen = Mutex<[Double]>([])
        let start = now()
        let m = try await client(port).measure(phone, seconds: 1) { p in seen.withLock { $0.append(p) } }
        #expect(now() - start < 4)
        print("Loopback: to phone \(Rate.text(m.toPhoneBitsPerSecond)), from phone \(Rate.text(m.fromPhoneBitsPerSecond))")
        #expect(m.toPhoneBitsPerSecond > 1e8 && m.fromPhoneBitsPerSecond > 1e8)
        let progress = seen.withLock { $0 }
        #expect(progress == progress.sorted() && progress.last == 1 && progress.allSatisfy { (0...1).contains($0) })

        var names: [String] = []
        for await e in r.events {
            switch e {
            case .listening: names.append("listening")
            case .macConnected: names.append("connected")
            case .testing: names.append("testing")
            case .testFinished(let t): names.append("finished"); #expect(t.bitsPerSecond == m.toPhoneBitsPerSecond)
            case .macDisconnected: names.append("disconnected")
            default: names.append("other")
            }
            if names.last == "disconnected" { break }
        }
        #expect(names == ["listening", "connected", "testing", "testing", "finished", "disconnected"])
        await r.stop()
    }

    @Test func repeatedOperationsDontCollide() async throws {
        let (r, port) = await responder()
        for _ in 0..<50 { #expect(try await client(port).hello(phone).model == "iPhone0,0") }
        await r.stop()
    }

    @Test func sharesLibrary() async throws {
        let (r, port) = await responder()
        let a = CableAssessment(port: PortSnapshot(portNumber: 1, connected: false))
        let library = Wire.Library(current: a, records: [CableRecord(name: "Desk", assessment: a)])
        try await client(port).share(library, with: phone)
        for await e in r.events { if case .library(let got) = e { #expect(got == library); break } }
        let big = Wire.Library(current: nil, records: [CableRecord(name: String(repeating: "x", count: Wire.maxPayload), assessment: a)])
        await #expect(throws: Wire.WireError.tooLarge) { try await client(port).share(big, with: phone) }
        await r.stop()
    }

    @Test func overlongRequestIsCapped() async throws {
        let (r, port) = await responder()
        let link = try raw(port)
        try greet(link)
        try link.send(.startReceive, json: Wire.TestRequest(seconds: 1e9))
        let start = now()
        // Read slowly, so the time cap ends it and not the byte cap.
        let got = try link.receiveData(seconds: 60) { _ in usleep(5000) }
        #expect((4.5...7).contains(now() - start))
        #expect(got.total < Wire.maxBytes / 2)
        await r.stop()
    }

    @Test func endlessSenderIsCutOff() async throws {
        let (r, port) = await responder()
        let link = try raw(port)
        try greet(link)
        try link.send(.startSend, json: Wire.TestRequest(seconds: 0.1))
        let start = now()
        #expect(throws: SocketError.closed) { try link.sendData(seconds: 20) { _ in usleep(5000) } }
        #expect((3...4).contains(now() - start))
        await r.stop()
    }

    // MARK: Failures

    @Test func versionMismatchBothSides() async throws {
        var other = Wire.Hello(model: "iPhone0,0")
        other.version = 99
        let fake = try FakeServer(.loopback(0)) { [other] s in
            let link = FrameLink(socket: s, idle: 5)
            _ = try link.payload(Wire.Hello.self, length: link.expect(.hello))
            try link.send(.hello, json: other)
        }
        await #expect(throws: USBPhoneError.versionMismatch) { try await client(fake.port).hello(phone) }

        let (r, port) = await responder()
        let link = try raw(port)
        try link.send(.hello, json: other)
        #expect(try link.payload(Wire.Hello.self, length: link.expect(.hello)).version == Wire.version)
        #expect(throws: SocketError.closed) { try link.header() }
        await r.stop()
    }

    @Test(arguments: [0.2, 0.8]) func disconnectMidTest(after delay: Double) async throws {
        let (r, port) = await responder()
        let test = Task { try await client(port).measure(phone, seconds: 0.6) { _ in } }
        try await Task.sleep(for: .seconds(delay))
        await r.stop()
        let start = now()
        await #expect(throws: USBPhoneError.disconnected) { try await test.value }
        #expect(now() - start < 1)
    }

    @Test func frozenPhoneTimesOut() async throws {
        let silent = try FakeServer(.loopback(0)) { _ in sleep(5) }
        await #expect(throws: USBPhoneError.appNotOpen) { try await client(silent.port, helloWait: 0.3).hello(phone) }

        let stalls = try FakeServer(.loopback(0)) { s in
            let link = FrameLink(socket: s, idle: 5)
            _ = try link.payload(Wire.Hello.self, length: link.expect(.hello))
            try link.send(.hello, json: Wire.Hello(model: "iPhone0,0"))
            _ = try link.sendData(seconds: 0.1)
            sleep(5)
        }
        let start = now()
        await #expect(throws: USBPhoneError.disconnected) {
            try await client(stalls.port, idle: 0.5).measure(phone, seconds: 1) { _ in }
        }
        #expect(now() - start < 2)
    }

    @Test(arguments: [0.2, 0.8]) func cancelMidTest(after delay: Double) async throws {
        let (r, port) = await responder()
        let test = Task { try await client(port).measure(phone, seconds: 0.6) { _ in } }
        try await Task.sleep(for: .seconds(delay))
        let start = now()
        test.cancel()
        await #expect(throws: CancellationError.self) { try await test.value }
        #expect(now() - start < 0.5)
        // The phone is ready again at once.
        _ = try await client(port).hello(phone)
        await r.stop()
    }

    @Test func badFramesAreDropped() async throws {
        let (r, port) = await responder()
        // Not our protocol at all.
        var link = try raw(port)
        try link.socket.write(Data("GET / HTTP/1.1\r\n\r\n".utf8), deadline: now() + 1)
        try expectDropped(link)
        // Hello claiming 4 GB, and one over the cap for small messages.
        for length: [UInt8] in [[255, 255, 255, 255], [0, 1, 0, 0]] {
            link = try raw(port)
            try link.socket.write(Data([1] + length), deadline: now() + 1)
            try expectDropped(link)
        }
        // After a good hello: bad kind, junk JSON, data out of turn, empty data frames.
        link = try raw(port); try greet(link)
        try link.socket.write(Data([99, 0, 0, 0, 0]), deadline: now() + 1)
        try expectDropped(link)
        link = try raw(port); try greet(link)
        try link.send(.startSend, Data("junk".utf8))
        try expectDropped(link)
        link = try raw(port); try greet(link)
        try link.send(.data, Data(count: 10))
        try expectDropped(link)
        link = try raw(port); try greet(link)
        try link.send(.startSend, json: Wire.TestRequest(seconds: 1))
        try link.send(.data)
        try expectDropped(link)
        _ = try await client(port).hello(phone)
        await r.stop()
    }

    @Test func badPhoneRepliesGiveNoNumber() async throws {
        let replies: [Data] = [Data([4, 255, 255, 255, 255]), Data("nonsense".utf8), Wire.header(.done, length: 0)]
        for reply in replies {
            let fake = try FakeServer(.loopback(0)) { s in
                let link = FrameLink(socket: s, idle: 5)
                _ = try link.payload(Wire.Hello.self, length: link.expect(.hello))
                try link.send(.hello, json: Wire.Hello(model: "iPhone0,0"))
                _ = try link.payload(Wire.TestRequest.self, length: link.expect(.startReceive))
                try s.write(reply, deadline: now() + 1)
                _ = try? link.header()
            }
            await #expect(throws: USBPhoneError.versionMismatch) { try await client(fake.port).measure(phone, seconds: 0.2) { _ in } }
        }
    }

    /// Well-formed answers whose timing can't be true.
    @Test(arguments: [1e-6, 60.0]) func impossibleTimingGivesNoNumber(seconds: Double) async throws {
        let fake = try FakeServer(.loopback(0)) { s in
            let link = FrameLink(socket: s, idle: 5)
            _ = try link.payload(Wire.Hello.self, length: link.expect(.hello))
            try link.send(.hello, json: Wire.Hello(model: "iPhone0,0"))
            _ = try link.payload(Wire.TestRequest.self, length: link.expect(.startReceive))
            try link.send(.done, json: Wire.TestResult(bytes: link.sendData(seconds: 0.4), seconds: 0.4))
            _ = try link.payload(Wire.TestRequest.self, length: link.expect(.startSend))
            _ = try link.receiveData(seconds: 0.4)
            try link.send(.done, json: Wire.TestResult(bytes: 1 << 20, seconds: seconds))
            _ = try? link.header()
        }
        await #expect(throws: USBPhoneError.versionMismatch) { try await client(fake.port).measure(phone, seconds: 0.4) { _ in } }
    }

    // MARK: Listening

    @Test func onlyOneMacAtATime() async throws {
        let (r, port) = await responder()
        // One that is only waiting is replaced.
        let waiting = try raw(port)
        try greet(waiting)
        _ = try await client(port).hello(phone)
        #expect(throws: SocketError.closed) { try waiting.header() }
        // One in the middle of a test is left alone.
        let testing = try raw(port)
        try greet(testing)
        try testing.send(.startSend, json: Wire.TestRequest(seconds: 5))
        try testing.send(.data, Data(count: 10))
        await #expect(throws: USBPhoneError.disconnected) { try await client(port).hello(phone) }
        try testing.send(.done)
        _ = try testing.payload(Wire.TestResult.self, length: testing.expect(.done))
        await r.stop()
    }

    @Test func quietConnectionIsClosed() async throws {
        let (r, port) = await responder(idle: 0.3)
        let link = try raw(port)
        try greet(link)
        let start = now()
        #expect(throws: SocketError.closed) { try link.header() }
        #expect(now() - start < 2)
        await r.stop()
    }

    @Test func stopAndStart() async throws {
        let (first, port) = await responder()
        await first.stop()
        let r = PhoneResponder(model: "iPhone0,0", port: port)
        for _ in 0..<5 {
            await r.start()
            await r.start()
            _ = try await client(port).hello(phone)
            await r.stop()
            await #expect(throws: USBPhoneError.disconnected) { try await client(port).hello(phone) }
        }
    }

    @Test(arguments: [true, false]) func recoversFromDeadSocket(restart: Bool) async throws {
        let (r, port) = await responder()
        // What a killed socket looks like: the descriptor is there but no longer listens.
        let dead = socket(AF_INET, SOCK_STREAM, 0)
        dup2(dead, await r.listener)
        close(dead)
        #expect(throws: (any Error).self) { try raw(port) }
        // Either the app calls start(), or the listening thread notices by itself.
        if restart { await r.start() } else { try await Task.sleep(for: .seconds(1.5)) }
        _ = try await client(r.boundPort).hello(phone)
        await r.stop()
    }

    @Test func reachableOnLoopbackOnly() async throws {
        let (r, port) = await responder()
        #expect(PhoneServer.localAddress(await r.listener).host == INADDR_LOOPBACK)
        #expect(throws: Never.self) { try raw(port) }
        var list: UnsafeMutablePointer<ifaddrs>?
        #expect(getifaddrs(&list) == 0)
        defer { freeifaddrs(list) }
        var tried = 0
        for i in sequence(first: list!, next: { $0.pointee.ifa_next }) {
            guard let a = i.pointee.ifa_addr else { continue }
            let family = Int32(a.pointee.sa_family)
            var copy = sockaddr_storage()
            memcpy(&copy, a, Int(a.pointee.sa_len))
            if family == AF_INET {
                let ours = withUnsafeMutableBytes(of: &copy) { p in
                    p.bindMemory(to: sockaddr_in.self)[0].sin_port = port.bigEndian
                    return p.bindMemory(to: sockaddr_in.self)[0].sin_addr.s_addr
                }
                if ours == INADDR_LOOPBACK.bigEndian { continue }
            } else if family == AF_INET6 {
                withUnsafeMutableBytes(of: &copy) { $0.bindMemory(to: sockaddr_in6.self)[0].sin6_port = port.bigEndian }
            } else { continue }
            let fd = socket(family, SOCK_STREAM, 0)
            defer { close(fd) }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let ok = withUnsafePointer(to: &copy) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t($0.pointee.sa_len)) }
            }
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            _ = poll(&p, 1, 300)
            var peer = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let connected = withUnsafeMutablePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &size) }
            } == 0
            #expect(ok != 0 && !connected)
            tried += 1
        }
        print("No connection on \(tried) other addresses")
        await r.stop()
    }

    // MARK: macOS's USB service

    private static func device(_ id: Int, _ type: String?) -> [String: Any] {
        var properties: [String: Any] = ["DeviceID": id]
        properties["ConnectionType"] = type
        return ["DeviceID": id, "MessageType": "Attached", "Properties": properties]
    }

    @Test func onlyUSBPhonesCount() async throws {
        let fake = try FakeMux(devices: [Self.device(7, "USB"), Self.device(8, "Network"), Self.device(9, nil), Self.device(10, "usb?"), ["DeviceID": 11]])
        #expect(try fake.mux.phones() == [phone])
        let c = PhoneClient(connect: fake.mux.connect)
        for id in [8, 9, 10, 11, 12] {
            await #expect(throws: USBPhoneError.phoneNotFound) { try await c.hello(USBPhone(id: id)) }
        }
        #expect(fake.log.seen.withLock { $0.allSatisfy { $0.type == "ListDevices" } })
    }

    @Test(arguments: [(2, USBPhoneError.phoneNotFound), (3, .appNotOpen), (6, .serviceUnavailable)])
    func connectResults(code: Int, error: USBPhoneError) async throws {
        let fake = try FakeMux(devices: [Self.device(7, "USB")], connectResult: code)
        await #expect(throws: error) { try await PhoneClient(connect: fake.mux.connect).hello(phone) }
    }

    @Test func measuresThroughFakeService() async throws {
        let (r, port) = await responder()
        let fake = try FakeMux(devices: [Self.device(7, "USB")], phonePort: port)
        let c = PhoneClient(connect: fake.mux.connect)
        #expect(try await c.measure(phone, seconds: 0.4) { _ in }.best > 0)
        // 47017 with its bytes swapped.
        #expect(fake.log.seen.withLock { $0 } == [.init(type: "ListDevices"), .init(type: "Connect", device: 7, port: 43447)])
        let test = Task { try await c.measure(phone, seconds: 2) { _ in } }
        try await Task.sleep(for: .seconds(0.5))
        fake.server.hangUp()
        await #expect(throws: USBPhoneError.disconnected) { try await test.value }
        await r.stop()
    }

    @Test func brokenServiceIsReported() async throws {
        #expect(throws: USBPhoneError.serviceUnavailable) { try Usbmux(path: "/nonexistent").phones() }
        let path = NSTemporaryDirectory() + "sg-\(UInt32.random(in: 0 ... .max))"
        defer { unlink(path) }
        let fake = try FakeServer(.unix(path)) { try $0.write(Usbmux.pack([.max, 1, 8, 1]), deadline: now() + 1) }
        #expect(throws: USBPhoneError.serviceUnavailable) { try Usbmux(path: path).phones() }
        withExtendedLifetime(fake) {}
    }
}
#endif
