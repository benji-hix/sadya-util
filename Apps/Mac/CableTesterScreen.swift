import CableCore
import SwiftUI

struct CableTesterScreen: View {
    private enum Page: String, CaseIterable { case test = "Test", saved = "Saved cables" }

    let model: CableTesterModel
    @State private var page: Page
    @State private var path: [UUID] = []
    @State private var toSave: CableAssessment?
    @State private var name = ""

    init(model: CableTesterModel) {
        self.model = model
        #if DEBUG
        // `-page saved` or `-page record` starts there.
        let start = UserDefaults.standard.string(forKey: "page")
        _page = State(initialValue: start == "saved" || start == "record" ? .saved : .test)
        if start == "record", let first = model.store.records.first { _path = State(initialValue: [first.id]) }
        #else
        _page = State(initialValue: .test)
        #endif
    }

    var body: some View {
        @Bindable var store = model.store
        NavigationStack(path: $path) {
            Group {
                switch page {
                case .test: TestPage(model: model)
                case .saved: SavedPage(store: store)
                }
            }
            .sampleBanner()
            .navigationTitle("Cable Tester")
            .navigationDestination(for: UUID.self) { id in
                if let record = store.records.first(where: { $0.id == id }) { RecordDetail(record: record) }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $page) {
                        ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Save cable…", systemImage: "square.and.arrow.down") {
                        name = ""
                        toSave = model.assessment
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(page != .test || model.selected == nil || model.isTesting)
                    .help("Name this cable and keep its result")
                }
            }
        }
        .onChange(of: page) { path = [] }
        .alert("Save this cable", isPresented: Binding { toSave != nil } set: { if !$0 { toSave = nil } }, presenting: toSave) { assessment in
            TextField("Name", text: $name, prompt: Text("Black Anker, 1 m"))
            Button("Save") { store.add(assessment, name: name) }
            Button("Cancel", role: .cancel) {}
        } message: { assessment in
            Text("Result: \(assessment.headline). Use a name that helps you find this cable again.")
        }
        .alert("Saved cables", isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(store.problem ?? "")
        }
    }
}

private struct TestPage: View {
    @Bindable var model: CableTesterModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.ports.count > 1 {
                    Picker("Port", selection: $model.selectedPort) {
                        ForEach(model.ports) { Text(label($0)).tag(Int?.some($0.portNumber)) }
                    }
                    .fixedSize()
                    .disabled(model.isTesting)
                }
                if model.hasRead {
                    ResultHeadline(title: model.selected == nil ? "No cable" : "This cable", assessment: model.assessment)
                    SpeedTestCard(model: model)
                    FindingsCard(findings: model.assessment.findings)
                    if let advice = model.assessment.advice { AdviceCard(advice: advice) }
                    EvidenceKey()
                } else {
                    ProgressView("Reading the Mac's ports")
                        .frame(maxWidth: .infinity)
                        .padding(40)
                }
            }
            .padding(24)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func label(_ port: PortSnapshot) -> String {
        if let device = port.device { return "Port \(port.portNumber): \(device.name)" }
        if port.charger != nil { return "Port \(port.portNumber): charger" }
        return "Port \(port.portNumber)"
    }
}

private struct SpeedTestCard: View {
    let model: CableTesterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speed test").font(.headline).accessibilityAddTraits(.isHeader)
            if model.isTesting {
                ProgressView(value: model.progress) {
                    Text(model.isStopping ? "Stopping" : "Testing. Leave the cable plugged in.")
                }
                Button("Cancel", role: .cancel) { model.cancelTest() }
                    .disabled(model.isStopping)
                    .keyboardShortcut(.cancelAction)
            } else {
                Text(model.testHint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                }
                Button("Run speed test") { model.startTest() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color("AccentFill"))
                    .disabled(!model.canTest)
            }
        }
        .card()
    }
}

private struct SavedPage: View {
    let store: CableStore
    @State private var renaming: CableRecord?
    @State private var deleting: CableRecord?
    @State private var name = ""

    var body: some View {
        Group {
            if store.records.isEmpty {
                ContentUnavailableView("No saved cables", systemImage: "cable.connector",
                    description: Text("Test a cable, then choose Save cable to keep its result here."))
            } else {
                List(store.records) { record in
                    HStack(alignment: .top) {
                        NavigationLink(value: record.id) { RecordRow(record: record) }
                        Spacer()
                        Menu("Actions for \(record.name)", systemImage: "ellipsis.circle") { actions(record) }
                            .labelStyle(.iconOnly)
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                    }
                    .padding(.vertical, 6)
                    .contextMenu { actions(record) }
                }
            }
        }
        .alert("Rename cable", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { record in
            TextField("Name", text: $name)
            Button("Rename") { store.rename(record.id, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \"\(deleting?.name ?? "")\"?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { record in
            Button("Delete", role: .destructive) { store.delete(record.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the saved result. It can't be undone.")
        }
    }

    @ViewBuilder private func actions(_ record: CableRecord) -> some View {
        Button("Rename…") { name = record.name; renaming = record }
        Button("Delete…", role: .destructive) { deleting = record }
    }
}
