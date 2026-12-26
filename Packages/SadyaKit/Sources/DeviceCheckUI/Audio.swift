import AVFAudio
import DeviceCheckCore
#if os(macOS)
import CoreAudio
#endif

struct AudioProblem: Error, Equatable {
    let message: String
    static let headphones = AudioProblem(message: "Sound isn't going to the built-in speaker. Disconnect headphones and other audio devices, then try again. Nothing was played.")
    static let interrupted = AudioProblem(message: "Stopped, because the sound moved to another device.")
    static let interruptedMicrophone = AudioProblem(message: "Something else took over the microphone, such as a call. Try again when it's free.")
    static let externalMicrophone = AudioProblem(message: "The built-in microphone isn't in use. Disconnect other microphones or headsets, then try again.")
    static let denied = AudioProblem(message: "Sadya Util isn't allowed to use the microphone. You can change that in Settings, under Privacy & Security.")
    static let failed = AudioProblem(message: "The system couldn't start the audio test.")
}

/// iOS kept listening on another microphone than the one asked for.
struct MicrophoneRefused: Error {
    let inUse: String?
}

/// Plays the test sweep, and only ever through a built-in speaker. Never
/// changes the system volume.
@MainActor
final class TonePlayer {
    private var engine: AVAudioEngine?

    func play(_ target: TestTone.Target, channels: TestTone.Channels = .both) async throws {
        stop()
        try prepare(target)
        guard isBuiltIn(target) else { stop(); throw AudioProblem.headphones }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let tone = TestTone(target, volume: volume, channels: channels)
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = Self.buffer(tone, format: format) else { stop(); throw AudioProblem.failed }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        self.engine = engine
        do { try engine.start() } catch { stop(); throw AudioProblem.failed }
        defer { if self.engine === engine { stop() } }
        Self.start(player, buffer)

        let end = ContinuousClock.now + .seconds(TestTone.seconds + 0.1)
        while ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(50))
            guard self.engine === engine else { return }
            guard isBuiltIn(target), engine.isRunning else { throw AudioProblem.interrupted }
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func start(_ player: AVAudioPlayerNode, _ buffer: AVAudioPCMBuffer) {
        player.scheduleBuffer(buffer)
        player.play()
    }

    private static func buffer(_ tone: TestTone, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let samples = tone.samples(rate: format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for (index, sample) in samples.enumerated() {
            data[0][index] = tone.channels == .right ? 0 : sample
            data[1][index] = tone.channels == .left ? 0 : sample
        }
        return buffer
    }

    #if os(iOS)
    private var volume: Float? { AVAudioSession.sharedInstance().outputVolume }

    private func prepare(_ target: TestTone.Target) throws {
        let session = AVAudioSession.sharedInstance()
        do {
            // The earpiece is reachable only from this category. It doesn't record.
            try session.setCategory(target == .earpiece ? .playAndRecord : .playback, mode: .default, options: [])
            try session.setActive(true)
        } catch { throw AudioProblem.failed }
    }

    private func isBuiltIn(_ target: TestTone.Target) -> Bool {
        let wanted: AVAudioSession.Port = target == .earpiece ? .builtInReceiver : .builtInSpeaker
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy { $0.portType == wanted }
    }
    #else
    private var volume: Float? { nil }
    private func prepare(_ target: TestTone.Target) throws {}
    private func isBuiltIn(_ target: TestTone.Target) -> Bool { MacAudio.outputIsBuiltInSpeaker }
    #endif
}

/// Reads how loud a microphone is. Sound is measured as it arrives and never
/// kept, saved or played back.
@MainActor
final class Listener {
    private var engine: AVAudioEngine?
    private var stream: AsyncStream<Float>.Continuation?

    static func isAllowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    /// Names of the microphones that can be tested one at a time.
    func microphones() throws -> [String] {
        #if os(iOS)
        let port = try builtInPort()
        let names = (port.dataSources ?? []).map(\.dataSourceName)
        return names.isEmpty ? ["Built-in"] : names
        #else
        return ["Built-in"]
        #endif
    }

    /// Loudness readings, about ten a second, until `stop()`.
    func levels(microphone index: Int) async throws -> AsyncStream<Float> {
        pause()
        #if os(iOS)
        let port = try builtInPort()
        let session = AVAudioSession.sharedInstance()
        if let sources = port.dataSources, sources.indices.contains(index) {
            try await select(sources[index], on: port)
        } else {
            do { try session.setPreferredInput(port) } catch { throw AudioProblem.failed }
        }
        guard session.currentRoute.inputs.allSatisfy({ $0.portType == .builtInMic }) else { throw AudioProblem.externalMicrophone }
        #else
        guard MacAudio.inputIsBuiltIn else { throw AudioProblem.externalMicrophone }
        #endif

        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioProblem.failed }
        let (stream, continuation) = AsyncStream.makeStream(of: Float.self, bufferingPolicy: .bufferingNewest(50))
        Self.tap(engine.inputNode, format: format, continuation: continuation)
        do { try engine.start() } catch { throw AudioProblem.failed }
        self.engine = engine
        self.stream = continuation
        return stream
    }

    /// What went wrong since listening began, such as a call or a headset.
    var interruption: AudioProblem? {
        guard let engine else { return .interruptedMicrophone }
        #if os(iOS)
        let inputs = AVAudioSession.sharedInstance().currentRoute.inputs
        let isBuiltIn = !inputs.isEmpty && inputs.allSatisfy { $0.portType == .builtInMic }
        #else
        let isBuiltIn = MacAudio.inputIsBuiltIn
        #endif
        return isBuiltIn ? (engine.isRunning ? nil : .interruptedMicrophone) : .externalMicrophone
    }

    func stop() {
        pause()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Stops listening but keeps the audio session, because giving it up
    /// between microphones can undo the choice of the next one.
    func pause() {
        // Ends the readings, so nobody waits for a microphone that sends none.
        stream?.finish()
        stream = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Outside the main actor, because audio arrives on its own thread.
    private nonisolated static func tap(_ node: AVAudioInputNode, format: AVAudioFormat, continuation: AsyncStream<Float>.Continuation) {
        node.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let samples = UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
            continuation.yield(MicrophoneJudge.decibels(samples))
        }
    }

    #if os(iOS)
    /// The switch takes a moment, so this waits for it, and asks a second way
    /// if the first has no effect. Never credits the wrong microphone.
    private func select(_ source: AVAudioSessionDataSourceDescription, on port: AVAudioSessionPortDescription) async throws {
        let session = AVAudioSession.sharedInstance()
        let requests: [() throws -> Void] = [
            { try port.setPreferredDataSource(source); try session.setPreferredInput(port) },
            { try session.setInputDataSource(source) },
        ]
        for request in requests {
            do { try request() } catch { continue }
            for _ in 0..<10 {
                if session.inputDataSource?.dataSourceID == source.dataSourceID { return }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        throw MicrophoneRefused(inUse: session.inputDataSource?.dataSourceName)
    }

    private func builtInPort() throws -> AVAudioSessionPortDescription {
        let session = AVAudioSession.sharedInstance()
        do {
            // Measurement mode turns off most of the clean-up done for calls.
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
        } catch { throw AudioProblem.failed }
        guard let port = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { throw AudioProblem.externalMicrophone }
        return port
    }
    #endif
}

#if os(macOS)
/// Read-only questions about which audio devices the Mac is using.
enum MacAudio {
    static var outputIsBuiltInSpeaker: Bool {
        guard let device = device(kAudioHardwarePropertyDefaultOutputDevice), isBuiltIn(device) else { return false }
        // The headphone jack is built in too, so the source has to be the speaker.
        return read(device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) == fourCC("ispk")
    }
    static var inputIsBuiltIn: Bool {
        guard let device = device(kAudioHardwarePropertyDefaultInputDevice), isBuiltIn(device) else { return false }
        let source = read(device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeInput)
        return source == nil || source == fourCC("imic")
    }

    static var hasBuiltInSpeaker: Bool {
        devices.contains { isBuiltIn($0) && read($0, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) == fourCC("ispk") }
    }
    static var hasBuiltInMicrophone: Bool {
        devices.contains { isBuiltIn($0) && read($0, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeInput) == fourCC("imic") }
    }

    private static var devices: [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
    private static func isBuiltIn(_ device: AudioObjectID) -> Bool {
        read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) == kAudioDeviceTransportTypeBuiltIn
    }
    private static func device(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        read(AudioObjectID(kAudioObjectSystemObject), selector, kAudioObjectPropertyScopeGlobal).flatMap { $0 == 0 ? nil : $0 }
    }
    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func fourCC(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}
#endif
