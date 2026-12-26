#if os(iOS)
import StayAwakeCore
import SwiftUI

public struct StayAwakeScreen: View {
    @State private var controller = AwakeController()
    @State private var isDimmed = false
    @State private var lastTouch = Date.now
    @Environment(\.scenePhase) private var scenePhase

    private static let dimsAfter: TimeInterval = 60

    public init() {}

    public var body: some View {
        controls
            .overlay { if isDimmed { DimmedClock(wake: wake) } }
            .toolbarVisibility(isDimmed ? .hidden : .automatic, for: .navigationBar, .tabBar)
            .statusBarHidden(isDimmed)
            .persistentSystemOverlays(isDimmed ? .hidden : .automatic)
            .navigationTitle("Stay Awake")
            .onChange(of: scenePhase, initial: true) { _, phase in
                // Beside another app this one can be inactive but still visible.
                controller.sceneChanged(isOnScreen: phase != .background)
            }
            .onDisappear { controller.close() }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    controller.refresh()
                    if controller.session.state != .awake {
                        isDimmed = false
                    } else if Date.now.timeIntervalSince(lastTouch) >= Self.dimsAfter {
                        isDimmed = true
                    }
                }
            }
    }

    private var controls: some View {
        Form {
            Section {
                Toggle("Keep the screen on", isOn: Binding(
                    get: { controller.session.isOn },
                    set: { $0 ? controller.start() : controller.stop(); lastTouch = .now }
                ))
                Picker("Stop after", selection: Bindable(controller).limit) {
                    ForEach(AwakeLimit.allCases) { Text($0.title).tag($0) }
                }
                if controller.session.state == .awake {
                    Button("Dim now") { isDimmed = true }
                }
            } footer: {
                Text(status)
            }

            if controller.isLowPowerMode {
                Section {
                    Label("Low Power Mode is on, so the iPhone may lock anyway. You can turn it off in Settings > Battery.",
                          systemImage: "battery.25percent")
                }
            }

            Section("Using another app") {
                Text("iOS only lets this work while Stay Awake is on the screen. On iPhone Duo, that includes Split View, so you can keep it beside the app you're testing.")
                Text("To test an app full screen, go to Settings > Display & Brightness > Auto-Lock and choose Never. Change it back when you finish.")
            }

            Section("Before you leave it on") {
                Text("The iPhone stays unlocked, so anyone nearby can use it.")
                Text("This screen goes dark after a minute to protect the display. It lets the iPhone lock if it gets hot, or if the battery reaches 20% while unplugged.")
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in lastTouch = .now })
        .onChange(of: controller.limit) { lastTouch = .now }
    }

    private var status: String {
        switch controller.session.state {
        case .off: "Off. The iPhone locks as usual."
        case .awake:
            if let end = controller.session.endsAt {
                "On until \(end.formatted(date: .omitted, time: .shortened))."
            } else {
                "On until you stop it."
            }
        case .paused(.hot): "Paused because the iPhone is hot. It starts again when the iPhone cools down."
        case .paused(.lowBattery): "Paused because the battery is low. Plug in the iPhone to continue."
        case .finished: "The time limit was reached. The iPhone locks as usual."
        }
    }

    private func wake() {
        lastTouch = .now
        isDimmed = false
    }
}

/// Black, with small grey text that moves every minute so no pixel stays lit.
private struct DimmedClock: View {
    let wake: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let minute = Int(context.date.timeIntervalSince1970 / 60)
            GeometryReader { area in
                VStack(spacing: 4) {
                    Text(context.date, style: .time).font(.title2.monospacedDigit())
                    Text("Staying awake. Tap to show controls.").font(.caption)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Color(white: 0.4))
                .frame(maxWidth: 220)
                // Steps that don't divide evenly, so the text covers the screen.
                .position(
                    x: 110 + max(0, area.size.width - 220) * Double(minute * 7 % 11) / 10,
                    y: 60 + max(0, area.size.height - 120) * Double(minute * 5 % 13) / 12
                )
            }
        }
        .allowsHitTesting(false)
        // Takes the taps, so the strips beside the safe area work too.
        .background { Color.black.ignoresSafeArea().onTapGesture(perform: wake) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isButton, .isModal])
        .accessibilityAction(.default, wake)
    }
}
#endif
