import CableCore
import CableTransport
import Foundation
import Observation

@MainActor @Observable
final class CableTesterModel {
    enum PhoneStatus: Equatable {
        case none, several, serviceUnavailable
        /// Attached, first answer not in yet.
        case checking
        case appNotOpen, versionMismatch
        case ready(model: String)
    }
    /// One attachment of one phone to one port. A replug changes `phoneID`.
    struct Attachment: Equatable { var phoneID: Int; var port: Int }

    private(set) var hasRead = false
    private(set) var ports: [PortSnapshot] = []
    var selectedPort: Int?
    private(set) var phoneStatus = PhoneStatus.none
    private(set) var phonePort: PhonePort?
    private(set) var isTesting = false
    private(set) var isStopping = false
    private(set) var progress = 0.0
    private(set) var message: String?
    private var phone: USBPhone?
    private var measured: (attachment: Attachment, speed: SpeedMeasurement)?

    let store: CableStore
    private let sources: CableSources
    private var testTask: Task<Void, Never>?
    private var testAttachment: Attachment?
    private var linkTask: Task<Void, Never>?
    private var lastHello = ContinuousClock.Instant.now - .seconds(60)
    private var lastShared: Wire.Library?
    private var refreshCount = 0
    private var appliedRefresh = 0

    init(sources: CableSources, store: CableStore) {
        self.sources = sources
        self.store = store
    }

    // MARK: What the screen shows

    var selected: PortSnapshot? { ports.first { $0.portNumber == selectedPort } }

    var assessment: CableAssessment {
        assessment(for: selected ?? PortSnapshot(portNumber: 0, connected: false))
    }

    private func assessment(for port: PortSnapshot) -> CableAssessment {
        CableAssessment(port: port, measurement: measured?.attachment.port == port.portNumber ? measured?.speed : nil)
    }

    var attachment: Attachment? {
        guard let phone, case .port(let port) = phonePort else { return nil }
        return Attachment(phoneID: phone.id, port: port)
    }

    var canTest: Bool {
        guard case .ready = phoneStatus, let attachment else { return false }
        return !isTesting && attachment.port == selectedPort
    }

    /// Why a test can't start, or what will happen when it does.
    var testHint: String {
        switch phoneStatus {
        case .none: return "Connect your iPhone with the cable you want to test, then open Sadya Util on it."
        case .several: return "More than one iPhone is connected, so it isn't clear which cable a test would use. Leave only one connected."
        case .serviceUnavailable: return "This Mac can't look for iPhones right now. Unplug the iPhone and plug it back in. If that doesn't help, restart the Mac."
        case .checking: return "iPhone found. Checking for Sadya Util on it."
        case .appNotOpen: return "Open Sadya Util on your iPhone."
        case .versionMismatch: return "The Mac and iPhone have different versions of Sadya Util. Update both, then try again."
        case .ready:
            guard let attachment else {
                return "It isn't clear which port your iPhone is on, so a test can't be matched to a cable. Plug it straight into the Mac, without a hub or dock."
            }
            if attachment.port != selectedPort { return "Your iPhone is on port \(attachment.port). Choose that port to test its cable." }
            return "Sends test data to your iPhone and back for a few seconds. Nothing is saved on either device."
        }
    }

    // MARK: Polling

    /// Runs until cancelled. `isVisible` pauses reading while nobody can see it.
    func run(isVisible: @MainActor () -> Bool) async {
        while !Task.isCancelled {
            if !hasRead || isVisible() || isTesting {
                await refresh()
                updateLink()
            }
            try? await Task.sleep(for: .seconds(1))
        }
        cancelTest()
    }

    func refresh() async {
        refreshCount += 1
        let number = refreshCount
        let model: String? = if case .ready(let model) = phoneStatus { model } else { nil }
        async let snapshots = sources.snapshots(model)
        let phones: [USBPhone]?
        do { phones = try await sources.phones() } catch { phones = nil }
        let read = await snapshots
        // A slower, older read must not replace a newer one.
        guard number > appliedRefresh, !Task.isCancelled else { return }
        appliedRefresh = number
        apply(ports: read, phones: phones)
    }

    private func apply(ports read: [PortSnapshot], phones: [USBPhone]?) {
        let connected = read.filter(\.connected).sorted { $0.portNumber < $1.portNumber }
        if ports != connected { ports = connected }
        hasRead = true

        let found = phones?.count == 1 ? phones?.first : nil
        if found != phone || found == nil {
            phone = found
            lastShared = nil
            lastHello = .now - .seconds(60)
            let status: PhoneStatus = if let phones { phones.isEmpty ? .none : phones.count > 1 ? .several : .checking } else { .serviceUnavailable }
            if phoneStatus != status { phoneStatus = status }
        }

        let place = phone == nil ? nil : PhonePort.find(in: connected)
        if place != phonePort {
            phonePort = place
            if case .port(let number) = place { selectedPort = number }
        }
        if selected == nil {
            selectedPort = if case .port(let number) = PhonePort.find(in: connected) { number } else { connected.first?.portNumber }
        }

        // Never show one cable's speed for another.
        if let old = measured?.attachment {
            let phoneStays = phones?.contains { $0.id == old.phoneID } == true
            let portStays = connected.contains { $0.portNumber == old.port }
            let moved = attachment.map { $0 != old } ?? false
            if !phoneStays || !portStays || moved { measured = nil; message = nil }
        }
        if isTesting, let testAttachment, attachment != testAttachment { testTask?.cancel() }
    }

    // MARK: Talking to the phone

    private var library: Wire.Library {
        var current: CableAssessment?
        if let attachment, let port = ports.first(where: { $0.portNumber == attachment.port }) { current = assessment(for: port) }
        return Wire.Library(current: current, records: store.records)
    }

    /// Checks the app is open now and then, and sends the results when they
    /// have changed. One exchange at a time, never during a test.
    func updateLink() {
        guard let phone, !isTesting, linkTask == nil else { return }
        let isReady = if case .ready = phoneStatus { true } else { false }
        let helloDue = lastHello.duration(to: .now) >= .seconds(isReady ? 5 : 2)
        let library = library
        guard helloDue || (isReady && library != lastShared) else { return }
        linkTask = Task {
            defer { linkTask = nil }
            do {
                if helloDue {
                    lastHello = .now
                    let hello = try await sources.hello(phone)
                    guard self.phone == phone else { return }
                    let status = PhoneStatus.ready(model: hello.model)
                    // The port is read again with the model before anything is sent.
                    if phoneStatus != status { phoneStatus = status; lastShared = nil; return }
                }
                guard !isTesting, library != lastShared else { return }
                try await sources.share(Self.fitting(library), phone)
                if self.phone == phone { lastShared = library }
            } catch {
                guard self.phone == phone, !Task.isCancelled else { return }
                phoneStatus = Self.status(for: error)
                lastShared = nil
            }
        }
    }

    private static func status(for error: any Error) -> PhoneStatus {
        switch error as? USBPhoneError {
        case .serviceUnavailable: .serviceUnavailable
        case .versionMismatch: .versionMismatch
        case .phoneNotFound: .checking
        default: .appNotOpen
        }
    }

    /// The newest cables that fit in one message. All of them stay on the Mac.
    static func fitting(_ library: Wire.Library) -> Wire.Library {
        var result = library
        result.records.sort { $0.testedAt > $1.testedAt }
        while !result.records.isEmpty, let data = try? JSONEncoder().encode(result), data.count > Wire.maxPayload * 9 / 10 {
            result.records.removeLast(max(1, result.records.count / 10))
        }
        return result
    }

    // MARK: Speed test

    func startTest() {
        guard canTest, let phone, let attachment else { return }
        isTesting = true
        isStopping = false
        progress = 0
        message = nil
        measured = nil
        testAttachment = attachment
        testTask = Task {
            await linkTask?.value
            var speed: SpeedMeasurement?
            var failure: String?
            do {
                try Task.checkCancellation()
                speed = try await sources.measure(phone) { value in
                    Task { @MainActor in
                        guard self.testAttachment == attachment, value.isFinite else { return }
                        self.progress = max(self.progress, min(max(value, 0), 1))
                    }
                }
                try Task.checkCancellation()
            } catch is CancellationError {
                speed = nil
            } catch {
                if !Task.isCancelled { failure = Self.message(for: error) }
                speed = nil
            }
            // Read once more, so the result only lands on the cable it came from.
            // In its own task, because this one may have been cancelled.
            await Task { await refresh() }.value
            if self.attachment != attachment {
                message = "The connection changed during the test, so there is no result."
            } else if isStopping {
                message = "Test stopped."
            } else if let failure {
                message = failure
                lastHello = .now - .seconds(60)
            } else if let speed {
                measured = (attachment, speed)
            }
            testTask = nil
            testAttachment = nil
            isTesting = false
            isStopping = false
        }
    }

    func cancelTest() {
        guard isTesting else { return }
        isStopping = true
        testTask?.cancel()
        // The test may still be waiting for a slow check to finish.
        linkTask?.cancel()
    }

    private static func message(for error: any Error) -> String {
        switch error as? USBPhoneError {
        case .appNotOpen: "The test didn't start. Open Sadya Util on your iPhone and try again."
        case .versionMismatch: "The Mac and iPhone have different versions of Sadya Util. Update both, then try again."
        case .phoneNotFound, .disconnected: "The connection dropped during the test. Check both ends of the cable, then try again."
        case .serviceUnavailable: "This Mac couldn't reach the iPhone. Unplug it, plug it back in and try again."
        case nil: "The test didn't finish. Try again."
        }
    }

    #if DEBUG
    /// Fills the screen from samples. No port, phone or file is touched.
    static func sample() -> CableTesterModel {
        let model = CableTesterModel(sources: CableSources(
            snapshots: { _ in Sample.ports },
            phones: { Sample.hasPhone ? [USBPhone(id: 1)] : [] },
            hello: { _ in Wire.Hello(model: "Sample") },
            measure: { _, progress in
                for step in 1...30 { try await Task.sleep(for: .milliseconds(100)); progress(Double(step) / 30) }
                return Sample.speed
            },
            share: { _, _ in }), store: CableStore(sample: Sample.records))
        model.apply(ports: Sample.ports, phones: Sample.hasPhone ? [USBPhone(id: 1)] : [])
        if Sample.hasPhone { model.phoneStatus = .ready(model: "Sample") }
        if let speed = Sample.measurement, let attachment = model.attachment { model.measured = (attachment, speed) }
        if Sample.name == "testing" { model.isTesting = true; model.progress = 0.4 }
        return model
    }
    #endif
}
