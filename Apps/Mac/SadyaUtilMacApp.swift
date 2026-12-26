import CableCore
import NetworkUI
import SadyaCore
import StayAwakeUI
import SwiftUI

@main
struct SadyaUtilMacApp: App {
    @State private var cables = SadyaUtilMacApp.makeCables()

    var body: some Scene {
        Window("Sadya Util", id: "main") {
            Home(cables: cables)
                .frame(minWidth: 640, minHeight: 420)
                #if DEBUG
                .preferredColorScheme(UserDefaults.standard.string(forKey: "look").map { $0 == "dark" ? .dark : .light })
                #endif
        }
        .defaultSize(width: 900, height: 760)
    }

    private static func makeCables() -> CableTesterModel {
        #if DEBUG
        if Sample.isOn { return .sample() }
        if UserDefaults.standard.bool(forKey: "nophone") {
            var sources = CableSources.live
            sources.phones = { [] }
            return CableTesterModel(sources: sources, store: CableStore())
        }
        #endif
        return CableTesterModel(sources: .live, store: CableStore())
    }
}

private struct Home: View {
    let cables: CableTesterModel
    @State private var selection: Utility? = Self.startSelection

    private static var startSelection: Utility? {
        #if DEBUG
        // `-open networkToolkit` starts on that tool.
        if let utility = UserDefaults.standard.string(forKey: "open").flatMap(Utility.init) { return utility }
        #endif
        return Utility.allCases.first
    }

    var body: some View {
        NavigationSplitView {
            List(Utility.allCases, selection: $selection) { utility in
                Label(utility.title, systemImage: utility.symbol).help(utility.summary)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } detail: {
            if let selection {
                UtilityScreen(utility: selection, cables: cables)
            } else {
                ContentUnavailableView("Choose a tool", systemImage: "wrench.and.screwdriver")
            }
        }
    }
}

/// Every tool's Mac screen.
private struct UtilityScreen: View {
    let utility: Utility
    let cables: CableTesterModel

    var body: some View {
        switch utility {
        case .cableTester:
            CableTesterScreen(model: cables)
                .task {
                    if Sample.name == "testing" { return }
                    await cables.run { NSApp.occlusionState.contains(.visible) }
                }
        case .stayAwake:
            StayAwakeScreen()
        case .networkToolkit: NetworkToolkitScreen()
        }
    }
}
