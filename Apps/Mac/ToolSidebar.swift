import SadyaCore
import SwiftUI

/// The list of tools beside the open one.
struct ToolSidebar: View {
    @Binding var selection: Utility?

    var body: some View {
        List(Utility.allCases, selection: $selection) { utility in
            Label(utility.title, systemImage: utility.symbol).help(utility.summary)
                // Rows are otherwise known by their text id, which never matches a selection.
                .tag(utility)
        }
    }
}
