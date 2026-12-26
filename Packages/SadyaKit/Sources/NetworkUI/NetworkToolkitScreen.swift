import NetworkCore
import NetworkDiscovery
import SwiftUI

public struct NetworkToolkitScreen: View {
    @State private var model: NetworkToolkitModel
    @Environment(\.scenePhase) private var scenePhase

    public init() { _model = State(initialValue: Self.makeModel()) }

    private static func makeModel() -> NetworkToolkitModel {
        #if DEBUG
        if NetworkSample.isOn { return NetworkSample.model() }
        #endif
        return NetworkToolkitModel()
    }

    public var body: some View {
        Form {
            Section {
                Picker("Tool", selection: $model.tool) {
                    ForEach(NetworkTool.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if model.isWaitingForPermission {
                Section { Label(NetworkToolkitModel.permissionText, systemImage: "hand.raised") }
            }
            switch model.tool {
            case .devices: DevicesSection(model: model)
            case .ping: PingSection(model: model)
            case .dns: DNSSection(model: model)
            case .ports: PortsSection(model: model)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Network Toolkit")
        #if DEBUG
        .safeAreaInset(edge: .top, spacing: 0) {
            if NetworkSample.isOn {
                Text("Sample. Not a real network.").font(.callout.bold()).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(6).background(.yellow, ignoresSafeAreaEdges: [])
            }
        }
        #endif
        .onChange(of: scenePhase) { _, phase in if phase == .background { model.stop() } }
        .onDisappear { model.stop() }
    }
}

/// The host field, the start or stop button, and why the last run stopped short.
private struct RunSection<Fields: View>: View {
    @Bindable var model: NetworkToolkitModel
    let tool: NetworkTool
    let action: String
    let note: String
    @ViewBuilder var fields: Fields

    private var isRunning: Bool { model.running == tool }

    var body: some View {
        Section {
            fields
            HStack {
                Button(isRunning ? "Stop" : action) { isRunning ? model.stop() : model.start(tool) }
                if isRunning {
                    Spacer()
                    ProgressView().controlSize(.small).accessibilityLabel("Running")
                }
            }
            if let problem = model.problems[tool] { Label(problem, systemImage: "exclamationmark.triangle") }
        } footer: {
            Text(note)
        }
    }
}

private struct HostField: View {
    @Bindable var model: NetworkToolkitModel

    var body: some View {
        TextField("Host", text: $model.host, prompt: Text("Name or address"))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .onSubmit { model.start(model.tool) }
    }
}

// MARK: Ping

private struct PingSection: View {
    let model: NetworkToolkitModel

    var body: some View {
        RunSection(model: model, tool: .ping, action: "Ping", note: "Sends \(NetworkToolkitModel.pingCount) pings, one a second.") {
            HostField(model: model)
        }
        if let target = model.pingTarget {
            let stats = PingStatistics(model.attempts)
            Section(target) {
                LabeledContent("Answered", value: "\(stats.received) of \(stats.sent)")
                if let average = stats.average, let fastest = stats.fastest, let slowest = stats.slowest {
                    LabeledContent("Average time", value: average.shortText)
                    LabeledContent("Fastest and slowest", value: "\(fastest.shortText) to \(slowest.shortText)")
                } else if stats.sent > 0 {
                    Text("Nothing answered. The device may be off, or set to ignore pings.")
                }
            }
            Section {
                ForEach(model.attempts) { attempt in
                    LabeledContent("Ping \(attempt.id)", value: attempt.outcome.text)
                }
            }
        }
    }
}

extension PingAttempt.Outcome {
    var text: String {
        switch self {
        case .reply(let time): time.shortText
        case .noReply: "No answer"
        case .failed(ENETDOWN), .failed(ENETUNREACH): "This device is offline"
        case .failed(EHOSTUNREACH), .failed(EHOSTDOWN): "Can't be reached"
        case .failed: "Couldn't be sent"
        }
    }
}

extension Duration {
    var shortText: String {
        let milliseconds = Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
        return milliseconds.formatted(.number.precision(.fractionLength(milliseconds < 10 ? 1 : 0))) + " ms"
    }
}

// MARK: DNS

private struct DNSSection: View {
    let model: NetworkToolkitModel

    var body: some View {
        RunSection(model: model, tool: .dns, action: "Look up", note: "Asks the DNS servers this device already uses. Enter an address to find its name.") {
            HostField(model: model)
        }
        if let target = model.dnsTarget {
            // The system gives the same answer for a missing name and a missing record.
            if model.running == nil, !model.dnsResults.isEmpty, model.dnsResults.allSatisfy({ $0.answer == .noRecords || $0.answer == .noSuchName }) {
                Section { Label("Nothing was found. \(target) may not exist.", systemImage: "questionmark.circle") }
            }
            ForEach(model.dnsResults) { result in
                Section("\(result.type.title) for \(target)") {
                    if case .records(let records) = result.answer {
                        ForEach(records, id: \.self) { record in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.value).textSelection(.enabled)
                                Text(detail(record, asked: result.type)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(result.answer.problem).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func detail(_ record: DNSRecord, asked: DNSRecordType) -> String {
        let life = Duration.seconds(record.timeToLive).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
        return record.type == asked ? "Valid for \(life)" : "\(record.type.title), an alias on the way. Valid for \(life)"
    }
}

extension DNSAnswer {
    var problem: String {
        switch self {
        case .records: ""
        case .noRecords: "No records of this type"
        case .noSuchName: "This name doesn't exist"
        case .timedOut: "The DNS server didn't answer in time"
        case .notAllowed: "Local network access is off"
        case .failed(let code): "The lookup failed (error \(code))"
        }
    }
}

// MARK: Ports

private struct PortsSection: View {
    @Bindable var model: NetworkToolkitModel

    var body: some View {
        RunSection(model: model, tool: .ports, action: "Check ports",
                   note: "Opens a TCP connection to each port and closes it at once. Check only devices you look after, because some networks treat this as an attack.") {
            HostField(model: model)
            TextField("Ports", text: $model.portText, prompt: Text("22, 80, 8000-8010"))
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
                .onSubmit { model.start(.ports) }
        }
        if let target = model.portTarget {
            Section {
                ForEach(model.portResults) { result in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(result.port)")
                            if let use = PortCheck.usualUse(of: result.port) { Text("Usually \(use)").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Image(systemName: result.state.symbol).foregroundStyle(result.state == .open ? .green : .secondary).accessibilityHidden(true)
                        Text(result.state.title)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(target)
            } footer: {
                if model.portResults.contains(where: { $0.state == .noAnswer }) {
                    Text("No answer can mean a firewall, or that the device is off.")
                }
            }
        }
    }
}

extension PortState {
    var title: String {
        switch self {
        case .open: "Open"
        case .closed: "Closed"
        case .noAnswer: "No answer"
        case .unreachable: "Can't be reached"
        case .notAllowed: "Not allowed"
        }
    }
    var symbol: String {
        switch self {
        case .open: "checkmark.circle.fill"
        case .closed: "xmark.circle"
        case .noAnswer: "questionmark.circle"
        case .unreachable: "exclamationmark.triangle"
        case .notAllowed: "hand.raised"
        }
    }
}

// MARK: Devices

private struct DevicesSection: View {
    @Bindable var model: NetworkToolkitModel

    var body: some View {
        RunSection(model: model, tool: .devices, action: "Scan", note: note) {
            if model.networks.count > 1 {
                Picker("Network", selection: $model.networkID) {
                    ForEach(model.networks) { Text(verbatim: "\($0.scanRange) (\($0.interface))").tag(Optional($0.id)) }
                }
            } else if let network = model.network {
                LabeledContent("Network", value: network.scanRange)
            }
            if model.running == .devices, let scan = model.scan {
                ProgressView(value: scan.progress).accessibilityLabel("Scan progress")
            }
        }
        if let scan = model.scan {
            Section {
                ForEach(scan.devices) { DeviceRow(device: $0, model: model) }
            } header: {
                Text("\(scan.devices.count) found")
            } footer: {
                if model.didFinishScan { Text(missing) }
            }
        }
    }

    private var note: String {
        let base = "Pings each address on this network and listens for the names devices share. Scan only networks you look after."
        guard let network = model.network, network.isScanPartial else { return base }
        return base + " This network is large, so only the \(LocalNetwork.scanLimit) addresses around this device are scanned."
    }

    private var missing: String {
        "A device that is asleep or ignores pings may be missing. Apple doesn't let apps read other devices' hardware (MAC) addresses."
    }
}

private struct DeviceRow: View {
    let device: NetworkDevice
    let model: NetworkToolkitModel

    var body: some View {
        DisclosureGroup {
            if let hostName = device.hostName { LabeledContent("Host name", value: hostName) }
            LabeledContent("Ping", value: device.isThisDevice ? "Not needed" : device.pingTime?.shortText ?? "No answer")
            if !device.services.isEmpty {
                LabeledContent("Offers", value: Set(device.services.map(\.title)).sorted().joined(separator: ", "))
            }
            HStack {
                Button("Ping") { open(.ping) }
                Button("Check ports") { open(.ports) }
            }
            .buttonStyle(.bordered)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name ?? (device.isThisDevice ? "This device" : "Unnamed device")).foregroundStyle(device.name == nil ? .secondary : .primary)
                Text(device.isThisDevice && device.name != nil ? "\(device.address), this device" : "\(device.address)")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }

    /// Fills in the address and changes tool. The person starts it themselves.
    private func open(_ tool: NetworkTool) {
        model.host = device.address.description
        model.tool = tool
    }
}
