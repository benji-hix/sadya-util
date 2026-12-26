import NetworkCore
import NetworkDiscovery
import Observation

enum NetworkTool: String, CaseIterable, Identifiable {
    case devices, ping, dns, ports
    var id: String { rawValue }
    var title: String {
        switch self {
        case .devices: "Devices"
        case .ping: "Ping"
        case .dns: "DNS"
        case .ports: "Ports"
        }
    }
}

struct PortResult: Identifiable, Hashable {
    let port: UInt16
    let state: PortState
    var id: UInt16 { port }
}

struct DNSResult: Identifiable, Hashable {
    let type: DNSRecordType
    let answer: DNSAnswer
    var id: UInt16 { type.rawValue }
}

/// What the tools reach out to, so tests and samples never touch a network.
struct NetworkSources: Sendable {
    var networks: @Sendable () -> [LocalNetwork]
    var needsPermission: @Sendable (IPAddress) -> Bool
    var waitForPermission: @Sendable (_ blocked: @Sendable () async -> Void) async -> Void
    var addresses: @Sendable (String) async throws(Resolver.Failure) -> [IPAddress]
    /// Makes a function that pings one address.
    var pinger: @Sendable (IPAddress) throws -> @Sendable () async throws -> Duration?
    var port: @Sendable (IPAddress, UInt16) async -> PortState
    var lookup: @Sendable (String, DNSRecordType) async -> DNSAnswer
    var scan: @Sendable (LocalNetwork) -> AsyncStream<DeviceScan.Update>
    var pause: @Sendable () async -> Void

    static let live = NetworkSources(
        networks: { LocalNetwork.scannable() },
        needsPermission: { LocalNetworkAccess.isNeeded(for: $0) },
        waitForPermission: { await LocalNetworkAccess.wait(blocked: $0) },
        addresses: { host async throws(Resolver.Failure) in try await Resolver.addresses(for: host) },
        pinger: { address in
            let socket = try EchoSocket(isIPv4: address.isIPv4)
            return { try await socket.ping(address, timeout: .seconds(2)) }
        },
        port: { await PortCheck.check($0, port: $1) },
        lookup: { await DNSService.lookup($0, $1) },
        scan: { DeviceScan.run(on: $0) },
        pause: { try? await Task.sleep(for: .seconds(1)) }
    )
}

/// Runs one tool at a time, and only while someone is looking at it.
@MainActor @Observable
final class NetworkToolkitModel {
    var tool: NetworkTool = .devices { didSet { if tool != oldValue { stop() } } }
    var host = ""
    var portText = "22, 80, 443"

    private(set) var running: NetworkTool?
    private(set) var isWaitingForPermission = false
    /// Why the last run of each tool couldn't finish.
    private(set) var problems: [NetworkTool: String] = [:]

    /// What the results below belong to, since the field can change afterwards.
    private(set) var pingTarget: String?
    private(set) var attempts: [PingAttempt] = []
    private(set) var dnsTarget: String?
    private(set) var dnsResults: [DNSResult] = []
    private(set) var portTarget: String?
    private(set) var portResults: [PortResult] = []

    private(set) var networks: [LocalNetwork] = []
    var networkID: LocalNetwork.ID? { didSet { if networkID != oldValue { stop(); clearScan() } } }
    private(set) var scan: DeviceScan.Update?
    private(set) var didFinishScan = false

    static let pingCount = 10

    @ObservationIgnored private let sources: NetworkSources
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var run = 0

    init(sources: NetworkSources = .live) {
        self.sources = sources
        refreshNetworks()
    }

    var network: LocalNetwork? { networks.first { $0.id == networkID } }

    func refreshNetworks() {
        networks = sources.networks()
        if network == nil { networkID = networks.first?.id }
    }

    func start(_ tool: NetworkTool) {
        stop()
        // Before the run begins, because a changed network stops the current run.
        if tool == .devices { refreshNetworks() }
        problems[tool] = nil
        run += 1
        let current = run
        running = tool
        task = Task {
            switch tool {
            case .devices: await runScan()
            case .ping: await runPing()
            case .dns: await runLookup()
            case .ports: await runPorts()
            }
            // A newer run may have replaced this one.
            if current == run { running = nil; isWaitingForPermission = false; task = nil }
        }
    }

    func stop() {
        run += 1
        task?.cancel()
        task = nil
        running = nil
        isWaitingForPermission = false
    }

    /// Waits for the current run. For tests.
    func finish() async { await task?.value }

    private func clearScan() { scan = nil; didFinishScan = false }

    // MARK: Tools

    private func runPing() async {
        attempts = []; pingTarget = nil
        guard let (name, address) = await target(for: .ping) else { return }
        pingTarget = name
        let ping: @Sendable () async throws -> Duration?
        do { ping = try sources.pinger(address) } catch { problems[.ping] = "This device couldn't start a ping."; return }
        for id in 1...Self.pingCount {
            let outcome: PingAttempt.Outcome
            do { outcome = try await ping().map { .reply($0) } ?? .noReply } catch { outcome = .failed((error as? SystemError)?.code ?? 0) }
            guard !Task.isCancelled else { return }
            attempts.append(PingAttempt(id: id, outcome: outcome))
            if id < Self.pingCount { await sources.pause() }
            guard !Task.isCancelled else { return }
        }
    }

    private func runLookup() async {
        dnsResults = []; dnsTarget = nil
        guard let host = typedHost(for: .dns) else { return }
        let address = IPAddress(host)
        if HostInput.isLocalName(host) { await permission() }
        guard !Task.isCancelled else { return }
        dnsTarget = host
        let name = address?.reverseName ?? host
        let types = address == nil ? DNSRecordType.common : [.ptr]
        let lookup = sources.lookup
        await withTaskGroup(of: DNSResult.self) { group in
            for type in types { group.addTask { DNSResult(type: type, answer: await lookup(name, type)) } }
            for await result in group where !Task.isCancelled {
                dnsResults.append(result)
                dnsResults.sort { types.firstIndex(of: $0.type)! < types.firstIndex(of: $1.type)! }
            }
        }
    }

    private func runPorts() async {
        portResults = []; portTarget = nil
        let ports: [UInt16]
        do { ports = try PortInput.ports(from: portText) } catch {
            problems[.ports] = switch error {
            case .empty: "Enter at least one port."
            case .tooMany: "Check up to \(PortInput.limit) ports at a time."
            case .invalid(let text): "\u{201C}\(text)\u{201D} isn't a port. Use numbers from 1 to 65535, such as 22, 80 or 8000-8010."
            }
            return
        }
        guard let (name, address) = await target(for: .ports) else { return }
        portTarget = name
        let check = sources.port
        await withTaskGroup(of: PortResult.self) { group in
            var left = ports.makeIterator()
            func next() { if !Task.isCancelled, let port = left.next() { group.addTask { PortResult(port: port, state: await check(address, port)) } } }
            for _ in 0..<8 { next() }
            while let result = await group.next() {
                guard !Task.isCancelled else { continue }
                portResults.append(result)
                portResults.sort { $0.port < $1.port }
                next()
            }
        }
        if portResults.contains(where: { $0.state == .notAllowed }) { problems[.ports] = Self.permissionText }
    }

    private func runScan() async {
        clearScan()
        guard let network else {
            problems[.devices] = "This device isn't on a network that can be scanned. Connect to Wi-Fi or Ethernet and try again."
            return
        }
        await permission()
        guard !Task.isCancelled else { return }
        for await update in sources.scan(network) {
            guard !Task.isCancelled else { return }
            scan = update
        }
        if !Task.isCancelled { didFinishScan = true }
    }

    // MARK: Steps they share

    private func typedHost(for tool: NetworkTool) -> String? {
        if let host = HostInput.host(from: host) { return host }
        problems[tool] = "Enter a name such as example.com, or an address such as 192.0.2.1."
        return nil
    }

    private func target(for tool: NetworkTool) async -> (name: String, address: IPAddress)? {
        guard let host = typedHost(for: tool) else { return nil }
        // Looking up a .local name needs the permission too.
        if HostInput.isLocalName(host) { await permission() }
        guard !Task.isCancelled else { return nil }
        let addresses: [IPAddress]
        do { addresses = try await sources.addresses(host) } catch {
            guard !Task.isCancelled else { return nil }
            problems[tool] = error == .notFound ? "No address was found for \(host)." : "The name couldn't be looked up. Check that this device is online."
            return nil
        }
        guard !Task.isCancelled, let address = addresses.first else { return nil }
        guard address.isSingleDevice else {
            problems[tool] = "\(address) reaches many devices at once. Enter the address of one device."
            return nil
        }
        if sources.needsPermission(address) { await permission() }
        guard !Task.isCancelled else { return nil }
        return (host == address.description ? host : "\(host) (\(address))", address)
    }

    private func permission() async {
        let current = run
        await sources.waitForPermission { [weak self] in await self?.showPermission(for: current) }
        if current == run { isWaitingForPermission = false }
    }

    private func showPermission(for run: Int) { if run == self.run { isWaitingForPermission = true } }

    #if os(macOS)
    static let permissionText = "Sadya Util needs access to your local network. Choose Allow if macOS asks. Otherwise turn it on in System Settings > Privacy & Security > Local Network."
    #else
    static let permissionText = "Sadya Util needs access to your local network. Choose Allow if iOS asks. Otherwise turn it on in Settings > Privacy & Security > Local Network."
    #endif
}
