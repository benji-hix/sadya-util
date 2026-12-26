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
                    draft = Draft(note, changing: contents)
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
            Section("This tag") { Text(contents.isWritable ? "Empty, and ready to write." : "Empty, but locked, so it can't be written.") }
        case .unreadable:
            Section("This tag") { Text("What's on this tag can't be read. It may be left from a write that was cut short.\(contents.isWritable ? " You can write to it again." : "")") }
        case .note(let note):
            noteSection(note)
            if !contents.others.isEmpty { lines(contents.others, title: "Also on this tag") }
            if let test = note.test { savedCable(note, test) }
        case .newer:
            Section { Text("Written by a newer version of Sadya Util. Update the app to read it.") } header: { Text("This tag") } footer: { lockedNote }
            if !contents.others.isEmpty { lines(contents.others, title: "Also on this tag") }
        case .foreign(let records):
            lines(records, title: "This tag")
        }
    }

    @ViewBuilder private var lockedNote: some View {
        if !contents.isWritable { Text("This tag is locked, so it can't be changed.") }
    }

    private func lines(_ lines: [String], title: String) -> some View {
        Section {
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
        } header: { Text(title) } footer: {
            Text("Not written by Sadya Util.\(contents.isWritable ? "" : " This tag is locked, so it can't be changed.")")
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
        } footer: { lockedNote }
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
    var isChange = false
    /// What the person has seen and chosen to change. Nil means ask at the tag.
    var replacing: TagContents?

    init() { note = TagNote(kind: .cable, name: "") }
    init(_ note: TagNote, changing contents: TagContents) {
        self.note = note
        isChange = true
        // Changing our note is no yes to erasing someone else's data beside it.
        replacing = contents.others.isEmpty ? contents : nil
    }
}

private struct TagEditor: View {
    let records: [CableRecord]
    let model: TagModel
    private let isChange: Bool
    private let replacing: TagContents?
    @State private var kind: TagNote.Kind
    @State private var name: String
    @State private var details: String
    @State private var test: TagNote.Test?
    /// The name that came with the test result, not typed by the person.
    @State private var filledName: String
    @Environment(\.dismiss) private var dismiss

    init(draft: Draft, records: [CableRecord], model: TagModel) {
        self.records = records
        self.model = model
        isChange = draft.isChange
        replacing = draft.replacing
        _kind = State(initialValue: draft.note.kind)
        _name = State(initialValue: draft.note.name)
        _details = State(initialValue: draft.note.details)
        _test = State(initialValue: draft.note.test)
        // A name that differs from the saved cable's was typed, so keep it.
        let saved = draft.note.test.map { test in records.first { $0.id == test.cableID }?.name ?? draft.note.name }
        _filledName = State(initialValue: saved ?? "")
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
            .navigationTitle(isChange ? "Change this tag" : "Write a tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.isBusy) } }
            .alert("Replace what's on this tag?", isPresented: isAsking, presenting: model.pending) { pending in
                Button("Replace", role: .destructive) { write(replacing: pending.found) }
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
            if name.isEmpty || name == filledName { name = record.name; filledName = record.name }
            test = TagNote.Test(record)
        })
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } })
    }

    private func write(replacing agreed: TagContents?) {
        let note = note
        Task { if await model.write(note, replacing: agreed) { dismiss() } }
    }

    private static func describe(_ found: TagContents) -> String {
        switch found.meaning {
        case .blank: "nothing"
        case .unreadable: "something that can't be read. Unreadable tags all look the same to this app, so use the same tag"
        case .note(let note):
            (["\u{201C}\(note.name)\u{201D}", note.test?.headline, note.details.isEmpty ? nil : note.details].compactMap { $0 } + found.others)
                .joined(separator: "; ")
        case .newer: (["a note from a newer version of Sadya Util"] + found.others).joined(separator: ", ")
        case .foreign(let lines): lines.joined(separator: ", ")
        }
    }
}
