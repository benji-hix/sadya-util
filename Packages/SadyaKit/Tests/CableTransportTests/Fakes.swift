#if os(macOS)
import CableCore
@testable import CableTransport
import Foundation
import Synchronization

/// Accepts connections and runs a script for each, on its own threads.
final class FakeServer: Sendable {
    let port: UInt16
    private let fd: Int32
    private let sockets = Mutex<[Socket]>([])

    init(_ address: Address, _ script: @escaping @Sendable (Socket) throws -> Void) throws {
        fd = try address.listen()
        if case .loopback = address { port = PhoneServer.localAddress(fd).port } else { port = 0 }
        _ = fcntl(fd, F_SETFL, 0)
        startThread("fake") { [fd, weak self] in
            while true {
                let c = accept(fd, nil, nil)
                guard c >= 0 else { return }
                let s = Socket(c, idle: 10)
                self?.sockets.withLock { $0.append(s) }
                startThread("fake connection") { try? script(s); s.shut() }
            }
        }
    }
    func hangUp() { sockets.withLock { $0.forEach { $0.shut() } } }
    deinit { hangUp(); close(fd) }
}

/// Speaks just enough of macOS's USB service protocol.
struct FakeMux {
    struct Seen: Equatable { var type: String; var device: Int?; var port: Int? }
    final class Log: Sendable { let seen = Mutex<[Seen]>([]) }

    let log = Log()
    let mux: Usbmux
    let server: FakeServer

    /// `phonePort` is where a successful Connect leads.
    init(devices: [[String: Any]], connectResult: Int = 0, phonePort: UInt16 = 0) throws {
        let path = NSTemporaryDirectory() + "sm-\(UInt32.random(in: 0 ... .max))"
        let list = try PropertyListSerialization.data(fromPropertyList: ["DeviceList": devices], format: .xml, options: 0)
        let result = try PropertyListSerialization.data(fromPropertyList: ["MessageType": "Result", "Number": connectResult], format: .xml, options: 0)
        mux = Usbmux(path: path, timeout: 2)
        server = try FakeServer(.unix(path)) { [log] s in
            let head = Usbmux.unpack(try s.read(16, deadline: now() + 5))
            let body = try s.read(Int(head[0]) - 16, deadline: now() + 5)
            let plist = try PropertyListSerialization.propertyList(from: body, format: nil) as! [String: Any]
            let type = plist["MessageType"] as! String
            log.seen.withLock { $0.append(Seen(type: type, device: plist["DeviceID"] as? Int, port: plist["PortNumber"] as? Int)) }
            let reply = type == "ListDevices" ? list : result
            try s.write(Usbmux.pack([UInt32(16 + reply.count), 1, 8, head[3]]) + reply, deadline: now() + 5)
            guard type == "Connect", connectResult == 0 else { return }
            let phone = try Address.loopback(phonePort).connect(idle: 10)
            startThread("fake pump") { pump(phone, s) }
            pump(s, phone)
        }
        unlinkLater = Unlink(path: path)
    }
    private let unlinkLater: Unlink
    private final class Unlink: Sendable {
        let path: String
        init(path: String) { self.path = path }
        deinit { unlink(path) }
    }
}

private func pump(_ from: Socket, _ to: Socket) {
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 18, alignment: 16)
    defer { buffer.deallocate(); from.shut(); to.shut() }
    while let n = try? from.readSome(buffer) {
        guard (try? to.write(UnsafeRawBufferPointer(rebasing: buffer[..<n]), deadline: now() + 10)) != nil else { return }
    }
}
#endif
