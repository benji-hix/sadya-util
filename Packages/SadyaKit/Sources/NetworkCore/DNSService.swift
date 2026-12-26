import dnssd
import Foundation

/// The system's DNS and Bonjour service, as async streams.
public enum DNSService {
    public enum Event: Sendable {
        case record(DNSRecord, isLast: Bool)
        case service(name: String, isAdded: Bool, interface: UInt32)
        case host(String)
        case address(IPAddress)
    }

    public struct Failure: Error, Equatable {
        public let code: Int32
        static let timedOut = Failure(code: Int32(kDNSServiceErr_Timeout))
    }

    /// Looks a name up with the DNS servers this device already uses.
    public static func lookup(_ name: String, _ type: DNSRecordType, timeout: Double = 6) async -> DNSAnswer {
        // A dot at the end stops the system adding its own search domain.
        let full = name.contains(".") && !name.hasSuffix(".") ? name + "." : name
        var records: [DNSRecord] = []
        do {
            for try await event in query(full, type, timeout: timeout) {
                guard case .record(let record, let isLast) = event else { continue }
                if !records.contains(record) { records.append(record) }
                // Aliases arrive first, so wait for the type that was asked for.
                if isLast, records.contains(where: { $0.type == type }) { break }
            }
        } catch let failure as Failure {
            if !records.isEmpty { return .records(records) }
            return switch Int(failure.code) {
            case kDNSServiceErr_NoSuchRecord: .noRecords
            case kDNSServiceErr_NoSuchName: .noSuchName
            case kDNSServiceErr_Timeout: .timedOut
            case kDNSServiceErr_PolicyDenied: .notAllowed
            default: .failed(failure.code)
            }
        } catch { return .timedOut }
        return records.isEmpty ? .timedOut : .records(records)
    }

    static func query(_ name: String, _ type: DNSRecordType, timeout: Double) -> AsyncThrowingStream<Event, any Error> {
        stream(timeout: timeout) { ref, context in
            DNSServiceQueryRecord(ref, DNSServiceFlags(kDNSServiceFlagsReturnIntermediates), 0, name, type.rawValue,
                                  UInt16(kDNSServiceClass_IN), { _, flags, _, error, name, type, _, length, data, ttl, context in
                let call = Call.from(context)
                guard error == kDNSServiceErr_NoError else { return call.fail(error) }
                guard flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, let name, let type = DNSRecordType(rawValue: type) else { return }
                let bytes = Array(UnsafeRawBufferPointer(start: data, count: Int(length)))
                guard let value = DNSRecord.value(type, bytes) else { return }
                let record = DNSRecord(name: DNSRecord.readable(String(cString: name).utf8), type: type, timeToLive: ttl, value: value)
                call.send(.record(record, isLast: flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0))
            }, context)
        }
    }

    /// Bonjour services of one type, until the stream is dropped.
    public static func browse(_ type: String) -> AsyncThrowingStream<Event, any Error> {
        stream(timeout: nil) { ref, context in
            DNSServiceBrowse(ref, 0, 0, type, "local.", { _, flags, interface, error, name, _, _, context in
                let call = Call.from(context)
                guard error == kDNSServiceErr_NoError, let name else { return call.fail(error) }
                call.send(.service(name: String(cString: name), isAdded: flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, interface: interface))
            }, context)
        }
    }

    /// The host name of the device offering a service.
    public static func host(ofService name: String, type: String, interface: UInt32) async -> String? {
        let events = stream(timeout: 5) { ref, context in
            DNSServiceResolve(ref, 0, interface, name, type, "local.", { _, _, _, error, _, host, _, _, _, context in
                let call = Call.from(context)
                guard error == kDNSServiceErr_NoError, let host else { return call.fail(error) }
                call.send(.host(String(cString: host)))
            }, context)
        }
        do { for try await case .host(let host) in events { return host } } catch {}
        return nil
    }

    /// The IPv4 address of a Bonjour host name.
    public static func address(ofHost host: String, interface: UInt32) async -> IPAddress? {
        let events = stream(timeout: 5) { ref, context in
            DNSServiceGetAddrInfo(ref, 0, interface, DNSServiceProtocol(kDNSServiceProtocol_IPv4), host, { _, _, _, error, _, address, _, context in
                let call = Call.from(context)
                guard error == kDNSServiceErr_NoError, let address, let ip = IPAddress(address) else { return call.fail(error) }
                call.send(.address(ip))
            }, context)
        }
        do { for try await case .address(let address) in events { return address } } catch {}
        return nil
    }

    private static func stream(
        timeout: Double?,
        start: @escaping (UnsafeMutablePointer<DNSServiceRef?>, UnsafeMutableRawPointer) -> DNSServiceErrorType
    ) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { continuation in
            let call = Call(continuation)
            continuation.onTermination = { _ in call.stop() }
            call.start(timeout: timeout, start)
        }
    }

    /// One request. `ref` is used on `queue` only, and the service calls back
    /// on that queue, so nothing arrives after `stop` has run there.
    private final class Call: @unchecked Sendable {
        private let queue = DispatchQueue(label: "sadya.dns")
        private let continuation: AsyncThrowingStream<Event, any Error>.Continuation
        private var ref: DNSServiceRef?

        init(_ continuation: AsyncThrowingStream<Event, any Error>.Continuation) { self.continuation = continuation }

        static func from(_ context: UnsafeMutableRawPointer?) -> Call { Unmanaged<Call>.fromOpaque(context!).takeUnretainedValue() }

        func start(timeout: Double?, _ begin: (UnsafeMutablePointer<DNSServiceRef?>, UnsafeMutableRawPointer) -> DNSServiceErrorType) {
            queue.sync {
                var code = begin(&ref, Unmanaged.passUnretained(self).toOpaque())
                if code == kDNSServiceErr_NoError { code = DNSServiceSetDispatchQueue(ref, queue) }
                if code != kDNSServiceErr_NoError { fail(code) }
            }
            if let timeout { queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.continuation.finish(throwing: Failure.timedOut) } }
        }
        func send(_ event: Event) { continuation.yield(event) }
        func fail(_ code: DNSServiceErrorType) { continuation.finish(throwing: Failure(code: code)) }
        /// Holds `self` until the request is gone.
        func stop() {
            queue.async {
                if let ref = self.ref { DNSServiceRefDeallocate(ref) }
                self.ref = nil
            }
        }
    }
}
