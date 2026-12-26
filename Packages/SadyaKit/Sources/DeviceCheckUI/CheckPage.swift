import DeviceCheckCore
import SwiftUI

/// The common layout for one check: what to do, something live, then answers.
struct CheckPage<Content: View, Actions: View>: View {
    let title: String
    let text: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 12) { actions }
                .controlSize(.large)
                .frame(maxWidth: 560)
                .padding(24)
        }
    }
}

struct WideButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        if prominent {
            Button(action: action) { label }.buttonStyle(.borderedProminent)
        } else {
            Button(action: action) { label }.buttonStyle(.bordered)
        }
    }
    private var label: some View { Text(title).frame(maxWidth: .infinity) }
}

struct ProblemText: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
    }
}

typealias Finish = (CheckResult) -> Void

/// Plays the sweep and asks what it sounded like.
struct SpeakerCheck: View {
    let item: CheckItem
    let finish: Finish
    @State private var player = TonePlayer()
    @State private var playing: Task<Void, Never>?
    @State private var hasPlayed = false
    @State private var problem: String?

    var body: some View {
        CheckPage(title: item.title, text: text) {
            WideButton(title: playing != nil ? "Stop" : hasPlayed ? "Play again" : "Play sound", prominent: !hasPlayed) {
                if let playing { playing.cancel(); player.stop() } else { play() }
            }
            .controlSize(.large)
            if let problem { ProblemText(message: problem) }
        } actions: {
            if hasPlayed {
                WideButton(title: "Sounds clear", prominent: true) { finish(.init(.passed, .judged)) }
                WideButton(title: "Silent or distorted") { finish(.init(.problem, .judged, "Silent or distorted.")) }
            } else if let problem {
                WideButton(title: "Can't test this now") { finish(.init(.couldNotTest, .measured, problem)) }
            }
        }
        .onDisappear { playing?.cancel(); player.stop() }
    }

    private var text: String {
        let sweep = "A three-second tone rises from low to high. Listen for rattling, crackling or gaps."
        return switch item {
        case .earpiece: sweep + " Hold the phone near your ear, as in a call, but don't press it against your ear. It plays quietly. If you hear nothing, turn the volume up a little and play it again."
        case .leftSpeaker: sweep + " It should come from the left side only. Start with the volume at about a third."
        case .rightSpeaker: sweep + " It should come from the right side only. Start with the volume at about a third."
        default:
            #if os(iOS)
            sweep + " Keep the phone away from your ears, with the volume at about a third. Sound can come from both ends, so one dead speaker is easy to miss: play it once with each end covered by a finger."
            #else
            sweep + " Start with the volume at about a third."
            #endif
        }
    }

    private func play() {
        problem = nil
        playing = Task {
            defer { playing = nil }
            do {
                switch item {
                case .earpiece: try await player.play(.earpiece)
                case .leftSpeaker: try await player.play(.loudspeaker, channels: .left)
                case .rightSpeaker: try await player.play(.loudspeaker, channels: .right)
                default: try await player.play(.loudspeaker)
                }
                hasPlayed = true
            } catch let error as AudioProblem {
                problem = error.message
            } catch {}
        }
    }
}

/// Listens on each built-in microphone in turn.
struct MicrophoneCheck: View {
    let finish: Finish
    private enum Phase: Equatable { case ready, listening(Int), missed(Int), failed(String, at: Int), done }
    private enum Finding { case heard, silent, refused }

    @State private var listener = Listener()
    @State private var phase = Phase.ready
    @State private var names: [String] = []
    @State private var found: [Int: Finding] = [:]
    /// The microphone iOS used instead, for each one it wouldn't switch to.
    @State private var usedInstead: [Int: String] = [:]
    @State private var level: Float = -160
    @State private var work: Task<Void, Never>?

    private static let patience: Duration = .seconds(12)

    var body: some View {
        CheckPage(title: "Microphones", text: "For each microphone, stay quiet for a second, then talk normally until it is marked. The sound is only measured. It is never recorded or saved.") {
            ForEach(names.indices, id: \.self) { index in
                HStack {
                    Image(systemName: symbol(index)).foregroundStyle(found[index] == .heard ? .green : .secondary)
                    Text(names[index])
                    Spacer()
                    if phase == .listening(index) {
                        Gauge(value: Double(max(0, min(1, (level + 80) / 70)))) { Text("Level") }
                            .gaugeStyle(.accessoryLinearCapacity).labelsHidden().frame(width: 120)
                    } else {
                        Text(status(index)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if case .missed(let index) = phase {
                ProblemText(message: "Nothing clear reached the \(names[index].lowercased()) microphone. Check that a case or finger isn't covering it.")
            }
            if case .failed(let message, _) = phase { ProblemText(message: message) }
        } actions: {
            switch phase {
            case .ready: WideButton(title: "Start listening", prominent: true) { start() }
            case .listening: EmptyView()
            case .done:
                WideButton(title: "Save result", prominent: true) { finish(result()) }
                WideButton(title: "Test again") { start() }
            case .missed(let index):
                WideButton(title: "Try again", prominent: true) { listen(from: index) }
                WideButton(title: "It doesn't respond") { found[index] = .silent; listen(from: index + 1) }
            case .failed(let message, let index):
                WideButton(title: "Try again", prominent: true) { names.isEmpty ? start() : listen(from: index) }
                WideButton(title: "Can't test this now") { finish(result(stoppedBy: message)) }
            }
        }
        .onDisappear { work?.cancel(); listener.stop() }
    }

    private func symbol(_ index: Int) -> String {
        switch found[index] {
        case .heard: "checkmark.circle.fill"
        case .silent: "xmark.circle.fill"
        case .refused: "questionmark.circle"
        case nil: "mic"
        }
    }
    private func status(_ index: Int) -> String {
        switch found[index] {
        case .heard: "Heard"
        case .silent: "Not heard"
        case .refused: usedInstead[index].map { "iOS stayed on \($0)" } ?? "iOS wouldn't switch"
        case nil: "Waiting"
        }
    }

    /// One dead microphone is a problem, whatever happened with the others.
    private func result(stoppedBy message: String? = nil) -> CheckResult {
        let list = { (finding: Finding?) in names.indices.filter { found[$0] == finding }.map { names[$0] }.joined(separator: ", ") }
        let heard = list(.heard), silent = list(.silent), untested = [list(.refused), list(nil)].filter { !$0.isEmpty }.joined(separator: ", ")
        var notes: [String] = []
        if !silent.isEmpty { notes.append("Not heard: \(silent).") }
        if !heard.isEmpty { notes.append("Heard: \(heard).") }
        if !untested.isEmpty { notes.append("Couldn't test: \(untested).") }
        let kept = Set(usedInstead.values).sorted().joined(separator: ", ")
        if !kept.isEmpty { notes.append("iOS stayed on: \(kept).") }
        if let message { notes.append(message) }
        let outcome: CheckResult.Outcome = !silent.isEmpty ? .problem : untested.isEmpty && message == nil ? .passed : .couldNotTest
        return .init(outcome, .measured, notes.joined(separator: " "))
    }

    private func start() {
        work = Task {
            let isAllowed = await Listener.isAllowed()
            // The check may have been closed while the question was open.
            guard !Task.isCancelled else { return }
            guard isAllowed else { phase = .failed(AudioProblem.denied.message, at: 0); return }
            do {
                names = try listener.microphones()
                found = [:]
                usedInstead = [:]
                listen(from: 0)
            } catch { fail(error, at: 0) }
        }
    }

    private func listen(from first: Int) {
        work?.cancel()
        work = Task {
            for index in first..<max(first, names.count) {
                phase = .listening(index)
                do {
                    guard try await hears(index) else {
                        if !Task.isCancelled { phase = .missed(index) }
                        return
                    }
                    found[index] = .heard
                } catch let refusal as MicrophoneRefused {
                    found[index] = .refused
                    usedInstead[index] = refusal.inUse
                } catch { fail(error, at: index); return }
            }
            guard !Task.isCancelled else { return }
            listener.stop()
            phase = .done
        }
    }

    private func hears(_ index: Int) async throws -> Bool {
        let levels = try await listener.levels(microphone: index)
        defer { listener.pause() }
        // Watches from the side, because a stopped microphone sends no readings.
        let watch = Task { () -> AudioProblem? in
            let end = ContinuousClock.now + Self.patience
            while ContinuousClock.now < end, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled, let problem = listener.interruption { listener.pause(); return problem }
            }
            if !Task.isCancelled { listener.pause() }
            return nil
        }
        defer { watch.cancel() }
        var judge = MicrophoneJudge()
        for await reading in levels {
            judge.add(reading)
            level = reading
            if judge.heard {
                if let problem = listener.interruption { throw problem }
                return true
            }
        }
        if !Task.isCancelled, let problem = await watch.value { throw problem }
        return false
    }

    private func fail(_ error: Error, at index: Int) {
        guard !Task.isCancelled else { return }
        listener.stop()
        phase = .failed((error as? AudioProblem ?? .failed).message, at: index)
    }
}
