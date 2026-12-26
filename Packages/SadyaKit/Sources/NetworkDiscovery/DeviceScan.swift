import NetworkCore

/// Finds devices on one attached network. It pings each address once or twice
/// and listens for Bonjour names. It opens no ports on other devices.
public enum DeviceScan {
    public struct Update: Sendable {
        public var devices: [NetworkDevice]
        /// From 0 to 1.
        public var progress: Double
        public init(devices: [NetworkDevice], progress: Double) { self.devices = devices; self.progress = progress }
    }

    /// Pings in flight at once, low enough for a home router.
    static let width = 48
    /// Bonjour answers trickle in, so listen at least this long.
    static let listening: Duration = .seconds(6)

    /// Ends by itself. Dropping the stream stops the scan.
    public static func run(on network: LocalNetwork) -> AsyncStream<Update> {
        AsyncStream { continuation in
            let task = Task {
                let collector = Collector(network: network, continuation: continuation)
                await collector.add(.thisDevice(network.address))
                await scan(network, into: collector)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func scan(_ network: LocalNetwork, into collector: Collector) async {
        await withTaskGroup(of: Void.self) { group in
            for type in BonjourTypes.all { group.addTask { await browse(type, into: collector) } }
            await withTaskGroup(of: Void.self) { main in
                main.addTask { await sweep(network, into: collector) }
                main.addTask { try? await Task.sleep(for: listening) }
            }
            group.cancelAll()
        }
        guard !Task.isCancelled else { return }
        await addNames(to: collector)
        await collector.progress(1)
    }

    private static func sweep(_ network: LocalNetwork, into collector: Collector) async {
        guard let socket = try? EchoSocket(isIPv4: true) else { return }
        let addresses = network.scanAddresses
        var done = 0
        // A sleeping phone often misses the first ping.
        for pass in 0..<2 {
            var left = (pass == 0 ? addresses : await collector.missing(from: addresses)).makeIterator()
            let total = Double(addresses.count * 2)
            if pass == 1 { done = addresses.count }
            await withTaskGroup(of: Void.self) { group in
                func next() {
                    guard !Task.isCancelled, let address = left.next() else { return }
                    group.addTask {
                        // A send error here means nobody is at that address.
                        if let time = try? await socket.ping(address, timeout: .seconds(1)) { await collector.add(.answered(address, time)) }
                    }
                }
                for _ in 0..<width { next() }
                while await group.next() != nil {
                    done += 1
                    await collector.progress(min(0.95, Double(done) / total))
                    next()
                }
            }
        }
    }

    private static func browse(_ type: String, into collector: Collector) async {
        await withTaskGroup(of: Void.self) { group in
            do {
                for try await case .service(let name, true, let interface) in DNSService.browse(type) {
                    group.addTask {
                        guard let host = await DNSService.host(ofService: name, type: type, interface: interface),
                              let address = await DNSService.address(ofHost: host, interface: interface) else { return }
                        let service = NetworkDevice.Service(type: type, name: DNSRecord.readable(name.utf8))
                        await collector.add(.service(service, host: host, address))
                    }
                }
            } catch {}
        }
    }

    private static func addNames(to collector: Collector) async {
        await withTaskGroup(of: Void.self) { group in
            var left = await collector.unnamed().makeIterator()
            func next() {
                guard !Task.isCancelled, let address = left.next() else { return }
                group.addTask {
                    if case .records(let records) = await DNSService.lookup(address.reverseName, .ptr, timeout: 3),
                       let name = records.last(where: { $0.type == .ptr })?.value {
                        await collector.add(.dnsName(address, name))
                    }
                }
            }
            // Each lookup holds a system connection, and an app has few of those.
            for _ in 0..<16 { next() }
            while await group.next() != nil { next() }
        }
    }

    private actor Collector {
        let network: LocalNetwork
        let continuation: AsyncStream<Update>.Continuation
        var list = DeviceList()
        var progress = 0.0

        init(network: LocalNetwork, continuation: AsyncStream<Update>.Continuation) {
            self.network = network
            self.continuation = continuation
        }

        /// Bonjour also hears devices on other networks, so those are left out.
        func add(_ finding: DeviceList.Finding) {
            let address = switch finding {
            case .thisDevice(let a), .answered(let a, _), .service(_, _, let a), .dnsName(let a, _): a
            }
            guard network.contains(address) else { return }
            list.add(finding)
            publish()
        }
        func progress(_ value: Double) { progress = max(progress, value); publish() }
        func missing(from addresses: [IPAddress]) -> [IPAddress] { addresses.filter { !list.contains($0) } }
        func unnamed() -> [IPAddress] { list.devices.filter { $0.hostName == nil }.map(\.address) }
        private func publish() { continuation.yield(Update(devices: list.devices, progress: progress)) }
    }
}
