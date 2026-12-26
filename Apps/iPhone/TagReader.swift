@preconcurrency import CoreNFC
import TagCore

/// Reads and writes one tag at a time. Swapped for a sample in the simulator.
protocol TagReading: Sendable {
    var isAvailable: Bool { get }
    func read() async throws -> TagContents
    /// Writes `note` unless the tag holds something other than `agreed`.
    func write(_ note: TagNote, replacing agreed: TagContents?) async throws -> TagWriteResult
}

enum TagWriteResult: Sendable, Equatable {
    case written(TagContents)
    /// Nothing was written. This is what the tag holds.
    case needsAgreement(TagContents)
}

enum TagProblem: Error, Equatable {
    case cancelled, timedOut, busy, notAllowed, turnedOff, notFormatted, readOnly, refused
    case tooSmall(needed: Int, capacity: Int)
    /// The tag moved away. When writing, it may hold only part of the note.
    case lostContact(whileWriting: Bool)

    var message: String {
        switch self {
        case .cancelled: ""
        case .timedOut: "No tag was found. Hold the top of the iPhone close to the tag and try again."
        case .busy: "The NFC reader is busy. Wait a moment and try again."
        case .notAllowed: "This copy of Sadya Util isn't allowed to use NFC."
        case .turnedOff: "NFC is off. Turn off Airplane Mode and try again."
        case .notFormatted: "This tag isn't set up for notes, so it can't be used here. Bank cards, passes and some keys are like this."
        case .readOnly: "This tag is locked, so it can't be changed. Use another tag."
        case .refused: "The tag refused the change, so it may be protected or worn out. Scan it to see what it holds, or use another tag."
        case .tooSmall(let needed, let capacity):
            "This note needs \(needed) bytes and the tag holds \(capacity). Shorten the name or details, or use a bigger tag."
        case .lostContact(whileWriting: false): "The tag moved away too soon. Hold the iPhone still and try again."
        case .lostContact(whileWriting: true): "The tag moved away before writing finished, so it may be incomplete. Write it again."
        }
    }
}

struct NFCTagReader: TagReading {
    var isAvailable: Bool { NFCNDEFReaderSession.readingAvailable }

    func read() async throws -> TagContents {
        guard case .written(let contents) = try await TagSession.run(.read) else { throw TagProblem.lostContact(whileWriting: false) }
        return contents
    }

    func write(_ note: TagNote, replacing agreed: TagContents?) async throws -> TagWriteResult {
        try await TagSession.run(.write(note, replacing: agreed))
    }
}

/// One showing of the system's scan sheet. Everything runs on `queue`.
private final class TagSession: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    enum Job { case read, write(TagNote, replacing: TagContents?) }

    private let job: Job
    private let queue = DispatchQueue(label: "com.benjihix.sadyautil.tags")
    private var session: NFCNDEFReaderSession?
    private var finish: CheckedContinuation<TagWriteResult, Error>?
    private var outcome: Result<TagWriteResult, TagProblem>?
    private var isWriting = false

    private init(_ job: Job) { self.job = job }

    static func run(_ job: Job) async throws -> TagWriteResult {
        let scan = TagSession(job)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                scan.queue.async { scan.begin(continuation) }
            }
        } onCancel: {
            scan.queue.async { scan.session?.invalidate() }
        }
    }

    private func begin(_ continuation: CheckedContinuation<TagWriteResult, Error>) {
        finish = continuation
        let session = NFCNDEFReaderSession(delegate: self, queue: queue, invalidateAfterFirstRead: false)
        session.alertMessage = switch job {
        case .read: "Hold the top of the iPhone near the tag."
        case .write: "Hold the top of the iPhone near the tag, and keep it there until it's done."
        }
        self.session = session
        session.begin()
    }

    // MARK: Endings
    // The caller hears back in `didInvalidateWithError`, once the sheet has let
    // go of the reader. A retry before that would find it busy.

    private func succeed(_ result: TagWriteResult, _ message: String) {
        guard finish != nil, outcome == nil else { return }
        outcome = .success(result)
        session?.alertMessage = message
        session?.invalidate()
    }

    private func fail(_ problem: TagProblem) {
        guard finish != nil, outcome == nil else { return }
        outcome = .failure(problem)
        session?.invalidate(errorMessage: problem.message)
    }

    // MARK: Session

    func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {}

    /// Not called, because `didDetect tags` is implemented.
    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {}

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        self.session = nil
        guard let finish else { return }
        self.finish = nil
        if let outcome { return finish.resume(with: outcome.mapError { $0 as Error }) }
        let problem: TagProblem = switch (error as? NFCReaderError)?.code {
        // Closing the sheet mid-write can leave a tag half written too.
        case _ where isWriting: .lostContact(whileWriting: true)
        case .readerSessionInvalidationErrorUserCanceled: .cancelled
        case .readerSessionInvalidationErrorSessionTimeout: .timedOut
        case .readerSessionInvalidationErrorSystemIsBusy: .busy
        case .readerErrorRadioDisabled: .turnedOff
        case .readerErrorSecurityViolation, .readerErrorUnsupportedFeature, .readerErrorIneligible, .readerErrorAccessNotAccepted: .notAllowed
        default: .lostContact(whileWriting: false)
        }
        finish.resume(throwing: problem)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [any NFCNDEFTag]) {
        // Used only on `queue`, where every callback arrives.
        nonisolated(unsafe) let session = session
        guard finish != nil, outcome == nil else { return }
        guard tags.count == 1, let first = tags.first else {
            session.alertMessage = "More than one tag is close by. Move the others away."
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.finish != nil, self.outcome == nil else { return }
                session.restartPolling()
            }
            return
        }
        nonisolated(unsafe) let tag = first
        session.connect(to: tag) { [self] error in
            if error != nil { return fail(.lostContact(whileWriting: false)) }
            tag.queryNDEFStatus { [self] status, capacity, error in
                if error != nil { return fail(.lostContact(whileWriting: false)) }
                if status == .notSupported { return fail(.notFormatted) }
                contents(of: tag, capacity: capacity, isWritable: status == .readWrite) { [self] contents in
                    handle(contents, on: tag)
                }
            }
        }
    }

    private func contents(of tag: any NFCNDEFTag, capacity: Int, isWritable: Bool, then: @escaping @Sendable (TagContents) -> Void) {
        nonisolated(unsafe) let tag = tag
        tag.readNDEF { [self] message, error in
            var records: [TagRecord] = []
            var isUnreadable = false
            if let message {
                records = message.records.map(TagRecord.init)
            } else if (error as? NFCReaderError)?.code == .ndefReaderSessionErrorZeroLengthMessage {
                // A new tag that has never been written.
            } else if isWriting || !tag.isAvailable || Self.isLostContact(error) {
                return fail(.lostContact(whileWriting: isWriting))
            } else {
                // Still in reach, so what it holds is the trouble.
                isUnreadable = true
            }
            then(TagContents(records: records, capacity: capacity, isWritable: isWritable, isUnreadable: isUnreadable))
        }
    }

    private static func isLostContact(_ error: Error?) -> Bool {
        switch (error as? NFCReaderError)?.code {
        case .readerTransceiveErrorTagConnectionLost, .readerTransceiveErrorRetryExceeded,
             .readerTransceiveErrorSessionInvalidated, .readerTransceiveErrorTagNotConnected: true
        default: false
        }
    }

    private func handle(_ contents: TagContents, on tag: any NFCNDEFTag) {
        nonisolated(unsafe) let tag = tag
        guard case .write(let note, let agreed) = job else { return succeed(.written(contents), "Tag read.") }
        switch TagWrite.decide(note, on: contents, replacing: agreed) {
        case .readOnly: fail(.readOnly)
        case .tooSmall(let needed, let capacity): fail(.tooSmall(needed: needed, capacity: capacity))
        case .askFirst: succeed(.needsAgreement(contents), "This tag isn't empty. Nothing was changed.")
        case .write(let records):
            isWriting = true
            tag.writeNDEF(NFCNDEFMessage(records: records.map(NFCNDEFPayload.init))) { [self] error in
                switch (error as? NFCReaderError)?.code {
                case nil where error == nil: break
                case .ndefReaderSessionErrorTagNotWritable: return fail(.readOnly)
                case .ndefReaderSessionErrorTagSizeTooSmall: return fail(.tooSmall(needed: records.size, capacity: contents.capacity))
                case .ndefReaderSessionErrorTagUpdateFailure where tag.isAvailable: return fail(.refused)
                default: return fail(.lostContact(whileWriting: true))
                }
                // Read it back, so "written" means the tag really holds it.
                self.contents(of: tag, capacity: contents.capacity, isWritable: true) { [self] now in
                    guard now.records == records else { return fail(.lostContact(whileWriting: true)) }
                    succeed(.written(now), "Tag written.")
                }
            }
        }
    }
}

private extension TagRecord {
    init(_ payload: NFCNDEFPayload) {
        self.init(format: payload.typeNameFormat.rawValue, type: payload.type, identifier: payload.identifier, payload: payload.payload)
    }
}

private extension NFCNDEFPayload {
    convenience init(_ record: TagRecord) {
        self.init(format: NFCTypeNameFormat(rawValue: record.format) ?? .unknown, type: record.type, identifier: record.identifier, payload: record.payload)
    }
}
