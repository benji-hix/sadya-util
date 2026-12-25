import CableCore
import CableTransport
import Observation
import UIKit

/// The iPhone's end of a cable test: answers the Mac and keeps what it sends.
@MainActor @Observable
final class PhoneCableModel {
    enum Connection: Equatable { case waiting, connected, testing, failed }
    /// What the Mac last sent.
    struct Received: Codable, Equatable { var library: Wire.Library; var at: Date }

    private(set) var connection = Connection.waiting {
        didSet { if (oldValue == .testing) != (connection == .testing) { keepAwake(connection == .testing) } }
    }
    private(set) var received: Received?
    private(set) var notice: String?

    private let responder: PhoneResponder?
    private let file: JSONFile<Received>?
    private var canSave = true
    private var timeout: Task<Void, Never>?
    /// The screen's sleep setting from before the test. Other tools use it too.
    private var idleTimerBefore: Bool?

    init() {
        #if DEBUG
        if Sample.isOn {
            responder = nil
            file = nil
            if Sample.name != "empty" { received = Received(library: .init(current: Sample.current, records: Sample.records), at: .now) }
            connection = Sample.name == "testing" ? .testing : Sample.hasPhone ? .connected : .waiting
            return
        }
        #endif
        responder = PhoneResponder(model: Self.hardwareModel)
        let file = JSONFile<Received>(url: AppFiles.url("from-mac.json"))
        self.file = file
        switch file.load() {
        case .missing: break
        case .value(let value): received = value
        case .movedAside: notice = "The last results couldn't be read. That file was kept aside. Connect to your Mac to get them again."
        case .blocked:
            canSave = false
            notice = "The last results couldn't be opened. New ones will show here but won't be kept."
        }
    }

    /// Runs for the app's whole life.
    func listen() async {
        guard let responder else { return }
        for await event in responder.events { handle(event) }
    }

    func start() async { await responder?.start() }

    func stop() async {
        timeout?.cancel()
        if responder != nil { connection = .waiting }
        await responder?.stop()
    }

    func retry() async {
        await stop()
        await start()
    }

    func handle(_ event: PhoneResponder.Event) {
        timeout?.cancel()
        switch event {
        case .listening: connection = .waiting
        case .macConnected, .testFinished: settle(to: .connected, thenWaitingAfter: 8)
        case .testing: settle(to: .testing, thenWaitingAfter: Wire.maxSeconds * 2 + 5)
        case .library(let library):
            settle(to: .connected, thenWaitingAfter: 8)
            keep(library)
        // The Mac connects briefly every few seconds, so a closed connection
        // only means it has gone when no other follows.
        case .macDisconnected:
            if connection != .waiting { settle(to: .connected, thenWaitingAfter: 8) }
        case .failed: connection = .failed
        }
    }

    private func settle(to state: Connection, thenWaitingAfter seconds: Double) {
        if connection != state { connection = state }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.connection = .waiting }
        }
    }

    private func keepAwake(_ testing: Bool) {
        let app = UIApplication.shared
        if testing {
            idleTimerBefore = app.isIdleTimerDisabled
            app.isIdleTimerDisabled = true
        } else if let before = idleTimerBefore {
            app.isIdleTimerDisabled = before
            idleTimerBefore = nil
        }
    }

    private func keep(_ library: Wire.Library) {
        let value = Received(library: library, at: .now)
        received = value
        guard canSave else { return }
        do { try file?.save(value); notice = nil } catch { notice = "The results are shown here but couldn't be kept on this iPhone." }
    }

    /// Such as "iPhone19,4". Not the phone's name.
    private static var hardwareModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
