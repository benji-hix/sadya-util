import AppKit
import SadyaCore
import SwiftUI
import Testing

@MainActor
struct ToolSidebarTests {
    @Observable final class Chosen { var tool: Utility? = .cableTester }

    private struct Host: View {
        @Bindable var chosen: Chosen
        var body: some View { ToolSidebar(selection: $chosen.tool) }
    }

    /// Selects each row of the real list, which is what a click does.
    @Test func choosingARowOpensItsTool() async throws {
        let chosen = Chosen()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(chosen: chosen))
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let table = try #require(Self.table(in: window.contentView))
        #expect(table.numberOfRows == Utility.allCases.count)
        #expect(table.selectedRow == 0, "the open tool is highlighted")
        for (row, tool) in Utility.allCases.enumerated().reversed() {
            table.selectRowIndexes([row], byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(100))
            #expect(chosen.tool == tool)
        }
    }

    private static func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        return view as? NSTableView ?? view.subviews.lazy.compactMap { table(in: $0) }.first
    }
}
