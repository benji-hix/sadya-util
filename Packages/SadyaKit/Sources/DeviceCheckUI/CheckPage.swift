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
        default: sweep + " Keep the phone away from your ears. Start with the volume at about a third."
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
    private enum Phase: Equatable { case ready, listening(Int), missed(Int), failed(String) }

    @State private var listener = Listener()
    @State private var phase = Phase.ready
    @State private var names: [String] = []
    @State private var heard: [Int: Bool] = [:]
    @State private var level: Float = -160
    @State private var work: Task<Void, Never>?

    private static let patience: Duration = .seconds(12)

    var body: some View {
        CheckPage(title: "Microphones", text: "Stay quiet for a second, then talk normally until each microphone is marked. The sound is only measured. It is never recorded or saved.") {
            ForEach(names.indices, id: \.self) { index in
                HStack {
                    Image(systemName: symbol(index)).foregroundStyle(heard[index] == true ? .green : .secondary)
                    Text(names[index])
                    Spacer()
                    if phase == .listening(index) {
                        Gauge(value: Double(max(0, min(1, (level + 80) / 70)))) { Text("Level") }
                            .gaugeStyle(.accessoryLinearCapacity).labelsHidden().frame(width: 120)
                    } else {
                        Text(heard[index].map { $0 ? "Heard" : "Not heard" } ?? "Waiting").foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if case .missed(let index) = phase {
                ProblemText(message: "Nothing clear reached the \(names[index].lowercased()) microphone. Check that a case or finger isn't covering it.")
            }
            if case .failed(let message) = phase { ProblemText(message: message) }
        } actions: {
            switch phase {
            case .ready: WideButton(title: "Start listening", prominent: true) { start() }
            case .listening: EmptyView()
            case .missed(let index):
                WideButton(title: "Try again", prominent: true) { listen(from: index) }
                WideButton(title: "It doesn't respond") { heard[index] = false; listen(from: index + 1) }
            case .failed(let message):
                WideButton(title: "Try again", prominent: true) { start() }
                WideButton(title: "Can't test this now") { finish(.init(.couldNotTest, .measured, message)) }
            }
        }
        .onDisappear { work?.cancel(); listener.stop() }
    }

    private func symbol(_ index: Int) -> String {
        switch heard[index] {
        case true?: "checkmark.circle.fill"
        case false?: "xmark.circle.fill"
        case nil: "mic"
        }
    }

    private func start() {
        work = Task {
            guard await Listener.isAllowed() else { phase = .failed(AudioProblem.denied.message); return }
            do {
                names = try listener.microphones()
                heard = [:]
                listen(from: 0)
            } catch { fail(error) }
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
                    heard[index] = true
                } catch { fail(error); return }
            }
            guard !Task.isCancelled else { return }
            listener.stop()
            let dead = names.indices.filter { heard[$0] != true }.map { names[$0] }
            finish(dead.isEmpty
                ? .init(.passed, .measured, "Heard: \(names.joined(separator: ", ")).")
                : .init(.problem, .measured, "Not heard: \(dead.joined(separator: ", "))."))
        }
    }

    private func hears(_ index: Int) async throws -> Bool {
        let levels = try listener.levels(microphone: index)
        defer { listener.stop() }
        let deadline = Task { try await Task.sleep(for: Self.patience); listener.stop() }
        defer { deadline.cancel() }
        var judge = MicrophoneJudge()
        for await reading in levels {
            judge.add(reading)
            level = reading
            if judge.heard { return true }
        }
        return false
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        listener.stop()
        phase = .failed((error as? AudioProblem ?? .failed).message)
    }
}
