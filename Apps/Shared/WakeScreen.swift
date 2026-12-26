import SwiftUI
import WakeCore

struct WakeScreen: View {
    private var store = WakeStore.shared
    @State private var editing: Draft?
    private var waker = Waker.shared

    var body: some View {
        Form {
            if let problem = store.loadProblem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Dismiss") { store.loadProblem = nil }
                }
            }
            Section {
                ForEach(store.computers) { row($0) }
                Button("Add a computer", systemImage: "plus") { editing = Draft() }
            } footer: {
                if store.computers.isEmpty { Text("Save a computer once, then wake it from here.") }
            }
            help
        }
        .formStyle(.grouped)
        .navigationTitle("Wake-on-LAN")
        .sheet(item: $editing) { WakeEditor(draft: $0, store: store) }
    }

    private func row(_ computer: WakeComputer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(computer.name).font(.headline)
                    Text(verbatim: [computer.mac.description, computer.address?.description].compactMap(\.self).joined(separator: "  ·  "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit", systemImage: "pencil") { editing = Draft(computer) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit \(computer.name)")
                Button { waker.wake(computer) } label: {
                    if waker.sending == computer.id { ProgressView().controlSize(.small) } else { Text("Wake") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(waker.sending != nil)
                .accessibilityLabel(waker.sending == computer.id ? "Sending to \(computer.name)" : "Wake \(computer.name)")
            }
            if let result = waker.result, result.id == computer.id {
                Label(result.text.message, systemImage: result.text.isGood ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(result.text.isGood ? Color.secondary : Color.orange)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var help: some View {
        Section("If it doesn't wake") {
            Text("Wake-on-LAN must be turned on in the computer first. On a PC it's usually in the BIOS and in the network adapter's settings. On a Mac it's \"Wake for network access\" in System Settings.")
            Text("It works best over a network cable. Many computers can't be woken over Wi-Fi.")
            #if os(iOS)
            Text("Add the computer's IP address if you can. Without Apple's approval, an iPhone app can only send to one address, not the whole network. That can fail once the computer has been asleep for a while. The Mac app doesn't have this limit.")
            #endif
        }
    }
}

/// Lives outside the screen, so leaving it doesn't stop the packets.
@MainActor @Observable
private final class Waker {
    static let shared = Waker()
    private(set) var sending: WakeComputer.ID?
    private(set) var result: (id: WakeComputer.ID, text: WakeText)?

    func wake(_ computer: WakeComputer) {
        guard sending == nil else { return }
        sending = computer.id
        result = nil
        Task {
            defer { sending = nil }
            guard let report = try? await WakeSender().wake(computer.mac, at: computer.address) else { return }
            let text = WakeText(report, on: .current)
            result = (computer.id, text)
            AccessibilityNotification.Announcement(text.message).post()
        }
    }
}

/// What the user has typed so far.
private struct Draft: Identifiable {
    let id: UUID
    let isNew: Bool
    var name = ""
    var mac = ""
    var address = ""

    init() { id = UUID(); isNew = true }
    init(_ computer: WakeComputer) {
        id = computer.id
        isNew = false
        name = computer.name
        mac = computer.mac.description
        address = computer.address?.description ?? ""
    }

    private var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    var macProblem: Bool { !mac.isEmpty && MACAddress(mac) == nil }
    var addressProblem: Bool { !trimmedAddress.isEmpty && IPv4Address(address) == nil }
    var computer: WakeComputer? {
        guard let parsed = MACAddress(mac), !addressProblem else { return nil }
        return WakeComputer(id: id, name: name, mac: parsed, address: IPv4Address(address))
    }
}

private struct WakeEditor: View {
    @State var draft: Draft
    let store: WakeStore
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Name", text: $draft.name) }
                Section {
                    LabeledContent("MAC address") {
                        TextField("MAC address", text: $draft.mac, prompt: Text(verbatim: "00:00:5E:00:53:01"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                    }
                } footer: {
                    if draft.macProblem {
                        Text("This isn't a full MAC address. It has 12 characters, 0 to 9 and A to F.").foregroundStyle(.orange)
                    } else {
                        Text("On Windows, run ipconfig /all and look for Physical Address. On a Mac, look in System Settings > Network > Details > Hardware. Use the network cable's address if it has one.")
                    }
                }
                Section {
                    LabeledContent("IP address (optional)") {
                        TextField("IP address (optional)", text: $draft.address, prompt: Text(verbatim: "192.0.2.10"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .keyboardType(.numbersAndPunctuation)
                            #endif
                    }
                } footer: {
                    if draft.addressProblem {
                        Text("This isn't a computer's IPv4 address, such as 192.0.2.10.").foregroundStyle(.orange)
                    } else {
                        Text("Helps most on an iPhone. It works best if the router always gives the computer the same address.")
                    }
                }
                if let problem = store.saveProblem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle") }
                }
                if !draft.isNew {
                    Section {
                        Button("Delete this computer", role: .destructive) { confirmsDelete = true }
                            .confirmationDialog("Delete this saved computer?", isPresented: $confirmsDelete) {
                                Button("Delete", role: .destructive) { if store.delete(draft.id) { dismiss() } }
                            }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(draft.isNew ? "Add a computer" : "Edit computer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if let computer = draft.computer, store.save(computer) { dismiss() } }
                        .disabled(draft.computer == nil)
                }
            }
        }
        .onDisappear { store.clearSaveProblem() }
        #if os(macOS)
        .frame(width: 460, height: 430)
        #endif
    }
}
