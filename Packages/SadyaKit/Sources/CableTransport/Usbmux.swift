#if os(macOS)
import CableCore
import Foundation

/// The two requests we make of macOS's own USB phone service: list what is
/// attached, and open a stream to our app's port. Nothing else is ever sent.
struct Usbmux: Sendable {
    var path = "/var/run/usbmuxd"
    var timeout = 5.0
    private static let maxReply = 1 << 20

    private struct Request: Encodable {
        var MessageType: String
        var DeviceID: Int?
        /// Network byte order, as an integer.
        var PortNumber: Int?
        var ProgName = "sadya-util"
        var ClientVersionString = "1"
        var kLibUSBMuxVersion = 3
    }
    private struct Devices: Decodable {
        struct Device: Decodable {
            struct Details: Decodable { var ConnectionType: String? }
            var DeviceID: Int?
            var Properties: Details?
        }
        var DeviceList: [Device]
    }
    private struct Reply: Decodable { var Number: Int }

    /// Only phones the service clearly says are on USB. It also lists phones
    /// over Wi-Fi, and testing one would report Wi-Fi speed as cable speed.
    func phones() throws -> [USBPhone] {
        let list: Devices = try ask(Request(MessageType: "ListDevices"), on: open())
        let ids = list.DeviceList.filter { $0.Properties?.ConnectionType == "USB" }.compactMap(\.DeviceID)
        return Set(ids).sorted().map { USBPhone(id: $0) }
    }

    /// Checks again that the phone is on USB, then opens a stream to our app on it.
    @Sendable func connect(_ phone: USBPhone) throws -> Socket {
        guard try phones().contains(phone) else { throw USBPhoneError.phoneNotFound }
        let socket = try open()
        let reply: Reply = try ask(Request(MessageType: "Connect", DeviceID: phone.id, PortNumber: Int(Wire.port.bigEndian)), on: socket)
        switch reply.Number {
        case 0: return socket
        case 2: throw USBPhoneError.phoneNotFound
        case 3: throw USBPhoneError.appNotOpen
        default: throw USBPhoneError.serviceUnavailable
        }
    }

    private func open() throws -> Socket {
        do { return try Address.unix(path).connect(idle: timeout) } catch { throw USBPhoneError.serviceUnavailable }
    }

    private func ask<T: Decodable>(_ request: Request, on socket: Socket) throws -> T {
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .xml
            let body = try encoder.encode(request)
            let deadline = now() + timeout
            // Length including this header, version 1, type 8 (plist), tag.
            try socket.write(Self.pack([UInt32(16 + body.count), 1, 8, 1]) + body, deadline: deadline)
            let head = Self.unpack(try socket.read(16, deadline: deadline))
            guard head[1] == 1, head[2] == 8, head[3] == 1, (17...Self.maxReply).contains(Int(head[0])) else {
                throw ProtocolError()
            }
            return try PropertyListDecoder().decode(T.self, from: socket.read(Int(head[0]) - 16, deadline: deadline))
        } catch { throw USBPhoneError.serviceUnavailable }
    }

    static func pack(_ words: [UInt32]) -> Data {
        words.reduce(into: Data()) { d, w in withUnsafeBytes(of: w.littleEndian) { d.append(contentsOf: $0) } }
    }
    static func unpack(_ data: Data) -> [UInt32] {
        let b = [UInt8](data)
        return stride(from: 0, to: b.count, by: 4).map { i in (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * UInt32($1)) } }
    }
}
#endif
