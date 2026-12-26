import CableCore
import NetworkUI
import SadyaCore
import StayAwakeUI
import SwiftUI

@main
struct SadyaUtiliPhoneApp: App {
    @State private var cables = PhoneCableModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Home(cables: cables)
                .task { await cables.listen() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await cables.start() }
            case .background: Task { await cables.stop() }
            default: break
            }
        }
    }
}

private struct Home: View {
    let cables: PhoneCableModel
    @State private var path = Self.startPath

    private static var startPath: NavigationPath {
        var path = NavigationPath()
        #if DEBUG
        // `-open cableTester` starts on that tool.
        if let utility = UserDefaults.standard.string(forKey: "open").flatMap(Utility.init) { path.append(utility) }
        #endif
        return path
    }

    var body: some View {
        NavigationStack(path: $path) {
            List(Utility.allCases) { utility in
                NavigationLink(value: utility) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(utility.title).font(.headline)
                            Text(utility.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: utility.symbol).foregroundStyle(.tint)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Sadya Util")
            .navigationDestination(for: Utility.self) { UtilityScreen(utility: $0, cables: cables) }
        }
    }
}

/// Every tool's iPhone screen.
private struct UtilityScreen: View {
    let utility: Utility
    let cables: PhoneCableModel

    var body: some View {
        switch utility {
        case .cableTester: PhoneCableScreen(model: cables)
        case .stayAwake: StayAwakeScreen()
        case .networkToolkit: NetworkToolkitScreen()
        }
    }
}
