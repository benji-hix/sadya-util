import CableCore
import SwiftUI
import TagCore

struct TagScreen: View {
    let cables: PhoneCableModel
    @State private var model = TagModel()
    @State private var draft: Draft?

    private var records: [CableRecord] { cables.received?.library.records ?? [] }

    var body: some View {
        Form {
            if model.isAvailable {
                Section {
                    Button { Task { await model.scan() } } label: { Label("Scan a tag", systemImage: "wave.3.right") }
                    Button { draft = Draft() } label: { Label("Write a tag", systemImage: "square.and.pencil") }
                } footer: {
                    Text("Hold the top of the iPhone against the tag.")
                }
                .disabled(model.isBusy)
            } else {
                Section { Text("This device can't read NFC tags. It needs an iPhone with NFC.") }
            }

            if let problem = model.problem {
                Section { Label(problem, systemImage: "exclamationmark.triangle") }
            }
            if let contents = model.contents {
                TagContentsSections(contents: contents, justWritten: model.justWritten, records: records) { note in
                    draft = Draft(note, replacing: contents.records)
                }
                .disabled(model.isBusy)
            }

            Section("Good to know") {
                Text("Anyone with a phone can read a tag, so don't put passwords on one.")
                Text("This app never locks a tag, so you can change it later. Someone else with an NFC app could change it too.")
            }
        }
        .sampleBanner()
        .navigationTitle("NFC Tags")
        .sheet(item: $draft) { TagEditor(draft: $0, records: records, model: model) }
    }
}

/// What the last scan found.
private struct TagContentsSections: View {
    let contents: TagContents
    let justWritten: Bool
    let records: [CableRecord]
    let edit: (TagNote) -> Void

    var body: some View {
        switch contents.meaning {
        case .blank:
            Section("This tag") { Text("Empty, and ready to write.") }
        case .note(let note):
            noteSection(note)
            if let test = note.test { savedCable(note, test) }
        case .newer:
            Section("This tag") { Text("Written by a newer version of Sadya Util. Update the app to read it.") }
        case .foreign(let lines):
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
            } header: { Text("This tag") } footer: { Text("Not written by Sadya Util.") }
        }
    }

    private func noteSection(_ note: TagNote) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(note.kind.title).font(.subheadline).foregroundStyle(.secondary)
                Text(note.name).font(.title2.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                if let test = note.test {
                    Text(test.headline).font(.headline)
                    EvidenceBadge(evidence: test.evidence)
                    Text("Tested \(test.testedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !note.details.isEmpty { Text(note.details).textSelection(.enabled) }
            if contents.isWritable { Button("Change this tag") { edit(note) } }
        } header: {
            Text(justWritten ? "Written to the tag" : "This tag")
        } footer: {
            if !contents.isWritable { Text("This tag is locked, so it can't be changed.") }
        }
    }

    @ViewBuilder private func savedCable(_ note: TagNote, _ test: TagNote.Test) -> some View {
        if let record = records.first(where: { $0.id == test.cableID }) {
            Section {
                NavigationLink { RecordDetail(record: record).navigationBarTitleDisplayMode(.inline) } label: { Text("See the full result") }
            }
        } else {
            Section { Text("The full result isn't on this iPhone. Connect it to the Mac that tested this cable to get it.") }
        }
    }
}

/// What the editor starts with.
struct Draft: Identifiable {
    let id = UUID()
    var note: TagNote
    /// What the tag held when the person chose to change it.
    var replacing: [TagRecord]?

    init() { note = TagNote(kind: .cable, name: "") }
    init(_ note: TagNote, replacing: [TagRecord]) { self.note = note; self.replacing = replacing }
}

private struct TagEditor: View {
    let records: [CableRecord]
    let model: TagModel
    private let replacing: [TagRecord]?
    @State private var kind: TagNote.Kind
    @State private var name: String
    @State private var details: String
    @State private var test: TagNote.Test?
    @Environment(\.dismiss) private var dismiss

    init(draft: Draft, records: [CableRecord], model: TagModel) {
        self.records = records
        self.model = model
        replacing = draft.replacing
        _kind = State(initialValue: draft.note.kind)
        _name = State(initialValue: draft.note.name)
        _details = State(initialValue: draft.note.details)
        _test = State(initialValue: draft.note.test)
    }

    private var note: TagNote { TagNote(kind: kind, name: name, details: details, test: kind == .cable ? test : nil) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) { ForEach(TagNote.Kind.allCases) { Text($0.title).tag($0) } }
                    TextField("Name", text: $name)
                    TextField("Details (optional)", text: $details, axis: .vertical)
                }
                if kind == .cable { savedCables }
                Section {
                    Button("Write to a tag") { write(replacing: replacing) }
                        .disabled(note.name.isEmpty || model.isBusy || !model.isAvailable)
                } footer: {
                    Text("Needs a tag that holds \(note.smallestSize) bytes. The smallest common tags (NTAG213) hold about 137.")
                }
                if let problem = model.problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle") }
                }
            }
            .navigationTitle(replacing == nil ? "Write a tag" : "Change this tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Replace what's on this tag?", isPresented: isAsking, presenting: model.pending) { pending in
                Button("Replace", role: .destructive) { write(replacing: pending.found.records) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("It holds: \(Self.describe($0.found)). You'll be asked to hold the iPhone near the tag again.") }
        }
        .interactiveDismissDisabled(model.isBusy)
        .onAppear { model.clearProblem() }
    }

    @ViewBuilder private var savedCables: some View {
        Section {
            if records.isEmpty, test == nil {
                Text("Cables you save on your Mac show up here after you connect this iPhone to it.").foregroundStyle(.secondary)
            } else {
                Picker("Test result", selection: choice) {
                    Text("None").tag(UUID?.none)
                    // On the tag, but not in this iPhone's list.
                    if let test, !records.contains(where: { $0.id == test.cableID }) {
                        Text("Keep the one on the tag").tag(UUID?.some(test.cableID))
                    }
                    ForEach(records) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
            if let test {
                VStack(alignment: .leading, spacing: 6) {
                    Text(test.headline).font(.headline)
                    EvidenceBadge(evidence: test.evidence)
                }
            }
        }
    }

    /// Choosing a cable fills in its name, unless another was typed.
    private var choice: Binding<UUID?> {
        Binding(get: { test?.cableID }, set: { id in
            guard let id else { test = nil; return }
            guard let record = records.first(where: { $0.id == id }) else { return }
            let isTyped = !name.isEmpty && !records.contains { $0.name == name }
            if !isTyped { name = record.name }
            test = TagNote.Test(record)
        })
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } })
    }

    private func write(replacing agreed: [TagRecord]?) {
        let note = note
        Task { if await model.write(note, replacing: agreed) { dismiss() } }
    }

    private static func describe(_ found: TagContents) -> String {
        switch found.meaning {
        case .blank: "nothing"
        case .note(let note): "\u{201C}\(note.name)\u{201D}"
        case .newer: "a note from a newer version of Sadya Util"
        case .foreign(let lines): lines.joined(separator: ", ")
        }
    }
}
