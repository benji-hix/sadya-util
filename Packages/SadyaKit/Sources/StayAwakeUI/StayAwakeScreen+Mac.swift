#if os(macOS)
import AppKit
import SwiftUI

/// The Mac can't keep an iPhone awake, so this explains what does.
public struct StayAwakeScreen: View {
    @State private var copied = false

    static let snippet = """
    #if DEBUG
    .onChange(of: scenePhase, initial: true) { _, phase in
        UIApplication.shared.isIdleTimerDisabled = phase == .active
    }
    #endif
    """

    static let property = #"@Environment(\.scenePhase) private var scenePhase"#

    public init() {}

    public var body: some View {
        Form {
            Section("On the iPhone") {
                Text("Open Sadya Util on the iPhone and turn on Stay Awake. It works while that screen is showing, including in Split View on iPhone Duo. A Mac has no supported way to do this for the iPhone.")
            }
            Section("While your own app is on the screen") {
                Text("Add this to the top view of the app you're building. It keeps the screen on in debug builds only, so it never reaches your users.")
                Text(verbatim: Self.snippet)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                Text("The view also needs this property:")
                Text(verbatim: Self.property)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy code") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(Self.snippet, forType: .string)
                }
            }
            Section("For any app") {
                Text("On the iPhone, go to Settings > Display & Brightness > Auto-Lock and choose Never. Change it back when you finish.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Stay Awake")
    }
}
#endif
