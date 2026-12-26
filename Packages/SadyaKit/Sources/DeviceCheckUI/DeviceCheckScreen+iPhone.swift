#if os(iOS)
import DeviceCheckCore
import SadyaCore
import SwiftUI

public struct DeviceCheckScreen: View {
    @State private var model = DeviceCheckModel(items: CheckItem.iPhone(hasHinge: false))
    @State private var shape = PhoneShape()

    public init() {}

    public var body: some View {
        CheckList(model: model, limits: "iOS gives apps no public way to read battery health or repair history. Look in Settings > Battery > Battery Health, and Settings > General > About for parts and service. Cameras, buttons, Face ID, wireless and charging aren't checked here.")
            .background { PhoneShapeReader(shape: $shape).accessibilityHidden(true) }
            .onChange(of: shape.hasHinge) { model.setItems(CheckItem.iPhone(hasHinge: shape.hasHinge)) }
            .fullScreenCover(item: Bindable(model).active) { item in
                PhoneCheck(item: item, cancel: model.cancel, skip: { model.skip(item) }, finish: { model.finish(item, $0) }).id(item)
            }
    }
}

private struct PhoneCheck: View {
    let item: CheckItem
    let cancel: () -> Void
    let skip: () -> Void
    let finish: Finish
    @State private var shape: PhoneShape?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let shape { check(shape) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PhoneShapeReader(shape: Binding { shape ?? PhoneShape() } set: { shape = $0 }).ignoresSafeArea() }
        .task {
            // A phone without a hinge may never report a change.
            try? await Task.sleep(for: .milliseconds(300))
            if shape == nil { shape = PhoneShape() }
        }
    }

    @ViewBuilder private func check(_ shape: PhoneShape) -> some View {
        if let wanted = item.surface, wanted != shape.surface, wanted != .only {
            page(CheckPage(title: item.title, text: wanted == .outer
                ? "Close the iPhone to check its outer screen. The check carries on there."
                : "Open the iPhone to check its inner screen. The check carries on there.") {} actions: {
                WideButton(title: "Skip for now", action: skip)
            })
        } else if item.surface != nil, !shape.fillsScreen {
            page(CheckPage(title: item.title, text: "Make Sadya Util fill the whole screen first. In Split View, only part of the screen would be checked.") {} actions: {
                WideButton(title: "Skip for now", action: skip)
            })
        } else {
            switch item {
            case .screen: ColorCheck(title: item.title, cancel: cancel, finish: finish)
            case .touch: TouchCheck(title: item.title, cancel: cancel, finish: finish)
            case .microphones: page(MicrophoneCheck(finish: finish).modifier(HoldsScreenOn()))
            case .motion: page(MotionCheck(finish: finish).modifier(HoldsScreenOn()))
            case .barometer: page(PressureCheck(finish: finish))
            case .proximity: page(ProximityCheck(finish: finish).modifier(HoldsScreenOn()))
            case .hinge: page(HingeCheck(shape: shape, finish: finish))
            case .loudspeaker, .earpiece, .leftSpeaker, .rightSpeaker: page(SpeakerCheck(item: item, finish: finish))
            }
        }
    }

    private func page(_ content: some View) -> some View {
        NavigationStack {
            content.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
        }
    }
}

/// For checks that run without a touch, so the iPhone doesn't lock halfway.
/// Lets go after three minutes, in case the phone is left lying around.
private struct HoldsScreenOn: ViewModifier {
    private final class Holder {}
    @State private var holder = Holder()
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase == .background) {
                ScreenHold.shared.set(scenePhase != .background, for: holder)
                try? await Task.sleep(for: .seconds(180))
                if !Task.isCancelled { ScreenHold.shared.set(false, for: holder) }
            }
            .onDisappear { ScreenHold.shared.set(false, for: holder) }
    }
}

private struct ColorCheck: View {
    let title: String
    let cancel: () -> Void
    let finish: Finish
    private final class Holder {}

    @State private var color: TestColor?
    @State private var hasSeenAll = false
    @State private var timedOut = false
    @State private var holder = Holder()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let color {
                color.color
                    .ignoresSafeArea()
                    .contentShape(.rect)
                    .onTapGesture { advance() }
                    .accessibilityLabel("\(color.name). Tap for the next color.")
                    .accessibilityAddTraits(.isButton)
                    .statusBarHidden()
                    .persistentSystemOverlays(.hidden)
                    .task(id: color) {
                        try? await Task.sleep(for: TestColor.longest)
                        if !Task.isCancelled { timedOut = true; self.color = nil }
                    }
            } else {
                intro
            }
        }
        .onChange(of: color) { hold() }
        .onChange(of: scenePhase) { if scenePhase == .background { color = nil }; hold() }
        .onDisappear { ScreenHold.shared.set(false, for: holder) }
    }

    private var intro: some View {
        NavigationStack {
            CheckPage(title: title, text: "Wipe the screen first. It fills with six plain colors, one at a time. Tap for the next one. Look for dots that stay dark or stay lit, lines, and uneven patches. Brightness isn't changed, so set it to a comfortable level.") {
                if timedOut { ProblemText(message: "Stopped after a minute on one color, to protect the screen.") }
            } actions: {
                if hasSeenAll {
                    WideButton(title: "Looks fine", prominent: true) { finish(.init(.passed, .judged)) }
                    WideButton(title: "I saw a problem") { finish(.init(.problem, .judged, "Dots, lines or uneven patches.")) }
                    WideButton(title: "Show the colors again") { start() }
                } else {
                    WideButton(title: "Show the colors", prominent: true) { start() }
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
        }
    }

    private func start() { timedOut = false; hasSeenAll = false; color = .black }
    private func advance() {
        if let next = color?.next { color = next } else { hasSeenAll = true; color = nil }
    }
    private func hold() { ScreenHold.shared.set(color != nil && scenePhase != .background, for: holder) }
}

private struct TouchCheck: View {
    let title: String
    let cancel: () -> Void
    let finish: Finish
    @State private var grid: TouchGrid?
    @State private var isPaused = true
    @State private var lifts = 0

    var body: some View {
        GeometryReader { area in
            ZStack {
                Canvas { context, _ in
                    guard let grid else { return }
                    for index in 0..<grid.count {
                        let box = Path(grid.rect(index).insetBy(dx: 1, dy: 1))
                        context.fill(box, with: .color(grid.touched.contains(index) ? .green : .gray.opacity(0.35)))
                    }
                }
                .accessibilityHidden(true)
                TouchReader(touched: touch, lifted: { lifts += 1 })
                if isPaused { card }
            }
            .onChange(of: area.size, initial: true) { _, size in
                // A new shape needs a new start: old cells don't match it.
                if grid?.size != size { grid = TouchGrid(size: size); isPaused = true }
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .task(id: lifts) {
            guard lifts > 0 else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { isPaused = true }
        }
    }

    private var hasStarted: Bool { grid?.touched.isEmpty == false }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            Text(hasStarted
                ? "\(grid?.missing ?? 0) squares haven't felt a touch yet. Go over them again slowly, including the edges."
                : "Slide a finger slowly over the whole screen until every square is green. Lift it for a moment to see these buttons again.")
                .fixedSize(horizontal: false, vertical: true)
            WideButton(title: hasStarted ? "Keep going" : "Start", prominent: true) { isPaused = false }
            if hasStarted {
                WideButton(title: "The gray squares don't respond") {
                    finish(.init(.problem, .measured, "\(grid?.missing ?? 0) of \(grid?.count ?? 0) squares felt no touch."))
                }
            }
            WideButton(title: "Cancel", action: cancel)
        }
        .controlSize(.large)
        .padding(20)
        .frame(maxWidth: 340)
        .background(.background, in: .rect(cornerRadius: 24))
        .shadow(radius: 12)
        .padding()
    }

    private func touch(_ points: [CGPoint]) {
        guard !isPaused, var new = grid else { return }
        lifts = 0
        points.forEach { new.touch($0) }
        grid = new
        if new.isComplete { finish(.init(.passed, .measured, "All \(new.count) squares felt a touch.")) }
    }
}

private struct MotionCheck: View {
    let finish: Finish
    @State private var reader = MotionReader()
    @State private var judges = AxisJudge.Sensor.allCases.map(AxisJudge.init)

    var body: some View {
        CheckPage(title: "Movement sensors", text: "Hold the phone firmly and turn it slowly in every direction: face up, face down, on each side, and all the way around. Keep it away from magnets.") {
            ForEach(judges, id: \.sensor) { judge in
                ProgressView(value: judge.progress) {
                    Label(judge.sensor.rawValue, systemImage: judge.passed ? "checkmark.circle.fill" : "circle.dashed")
                }
            }
        } actions: {
            WideButton(title: "Something doesn't respond") {
                finish(.init(.problem, .measured, "Not enough change from: \(judges.filter { !$0.passed }.map(\.sensor.rawValue).joined(separator: ", "))."))
            }
        }
        .task {
            reader.start()
            defer { reader.stop() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                for index in judges.indices { reader.feed(&judges[index]) }
                if judges.allSatisfy(\.passed) {
                    finish(.init(.passed, .measured, "Accelerometer, gyroscope and compass follow movement."))
                    return
                }
            }
        }
    }
}

private struct PressureCheck: View {
    let finish: Finish
    @State private var reader = PressureReader()
    @State private var judge = PressureJudge()
    @State private var isSlow = false

    var body: some View {
        CheckPage(title: "Air pressure sensor", text: "This takes a few seconds. iOS may ask to use motion data, which is how it shares this sensor.") {
            if let latest = judge.latest {
                Text("\(Int((latest * 10).rounded())) hPa").font(.title2.monospacedDigit())
            } else {
                ProgressView()
            }
        } actions: {
            if isSlow { WideButton(title: "It doesn't respond") { finish(.init(.problem, .measured, "No readings.")) } }
        }
        .task {
            guard PressureReader.isAvailable else {
                finish(.init(.couldNotTest, .measured, "iOS says this iPhone has no working air pressure sensor."))
                return
            }
            defer { reader.stop() }
            for await reading in reader.readings() {
                judge.add(reading)
                if let passed = judge.passed {
                    let value = "\(Int((reading * 10).rounded())) hPa"
                    finish(passed ? .init(.passed, .measured, "Read \(value).") : .init(.problem, .measured, "Read \(value), which isn't believable."))
                    return
                }
            }
            guard !Task.isCancelled else { return }
            finish(.init(.couldNotTest, .measured, PressureReader.isDenied ? "Sadya Util isn't allowed to use motion data." : "iOS stopped sending readings."))
        }
        .task { try? await Task.sleep(for: .seconds(15)); isSlow = true }
    }
}

private struct ProximityCheck: View {
    let finish: Finish
    @State private var judge = CoverJudge()

    var body: some View {
        CheckPage(title: "Proximity sensor", text: "Cover the top of the screen with your hand. The screen should go dark, then come back when you take your hand away. On iPhone Duo, close it first if nothing happens.") {
            Label(judge.wasCovered ? "Felt your hand" : "Waiting for your hand", systemImage: judge.wasCovered ? "checkmark.circle.fill" : "hand.raised")
        } actions: {
            WideButton(title: "Nothing happens") { finish(.init(.problem, .judged, "Didn't react to a hand.")) }
        }
        .task {
            let device = UIDevice.current
            device.isProximityMonitoringEnabled = true
            defer { device.isProximityMonitoringEnabled = false }
            guard device.isProximityMonitoringEnabled else {
                finish(.init(.couldNotTest, .measured, "iOS says there is no proximity sensor."))
                return
            }
            while !Task.isCancelled {
                judge.add(isCovered: device.proximityState)
                if judge.passed { finish(.init(.passed, .measured, "Reacted to a hand.")); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

private struct HingeCheck: View {
    let shape: PhoneShape
    let finish: Finish
    @State private var judge = HingeJudge()

    var body: some View {
        CheckPage(title: "Hinge", text: "Open the iPhone all the way, then close it, gently and in any order. Feel for grinding or looseness. The app can only tell that the angle is read.") {
            if let degrees = shape.degrees { Text("\(degrees)°").font(.largeTitle.monospacedDigit()) }
            Label("Fully open", systemImage: judge.sawOpen ? "checkmark.circle.fill" : "circle.dashed")
            Label("Closed", systemImage: judge.sawClosed ? "checkmark.circle.fill" : "circle.dashed")
        } actions: {
            WideButton(title: "Something is wrong") { finish(.init(.problem, .judged, "Doesn't open, close or read correctly.")) }
        }
        .onChange(of: shape, initial: true) {
            judge.add(isClosed: shape.isClosed, isFullyOpen: shape.isFullyOpen)
            if judge.passed { finish(.init(.passed, .measured, "Read fully open and closed.")) }
        }
    }
}
#endif
