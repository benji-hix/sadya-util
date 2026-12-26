import DeviceCheckCore
import Observation
import SwiftUI

@MainActor @Observable
final class DeviceCheckModel {
    private(set) var sheet: CheckSheet
    /// The check on screen now.
    var active: CheckItem?
    /// Going through the whole list rather than one check.
    private var isWalking = false

    init(items: [CheckItem]) { sheet = CheckSheet(items: items) }

    func setItems(_ items: [CheckItem], keepingFinished: Bool = false) {
        sheet.setItems(items, keepingFinished: keepingFinished, active: active)
    }

    func startAll() { isWalking = true; active = sheet.next() }
    func start(_ item: CheckItem) { isWalking = false; active = item }
    func cancel() { isWalking = false; active = nil }
    /// Leaves `item` unchecked and carries on with the rest of the list.
    func skip(_ item: CheckItem) {
        guard active == item else { return }
        active = isWalking ? sheet.next(after: item) : nil
    }
    func clear() { sheet.clear() }

    func finish(_ item: CheckItem, _ result: CheckResult) {
        guard active == item else { return }
        sheet.record(result, for: item)
        active = isWalking ? sheet.next(after: item) : nil
    }

    var report: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let name = "iPhone", system = "iOS"
        #else
        let name = "Mac", system = "macOS"
        #endif
        return sheet.report(
            device: "\(name) (\(Self.modelIdentifier))",
            system: "\(system) \(version.majorVersion).\(version.minorVersion)",
            date: Date.now.formatted(date: .abbreviated, time: .omitted)
        )
    }

    /// Such as "iPhone18,1". The same for every device of that model.
    private static var modelIdentifier: String {
        #if os(iOS)
        let key = "hw.machine"
        #else
        let key = "hw.model"
        #endif
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "unknown model" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return "unknown model" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// The list of checks with their results, the same in both apps.
struct CheckList: View {
    let model: DeviceCheckModel
    let limits: String
    @State private var isClearing = false

    var body: some View {
        Form {
            Section {
                if model.sheet.next() != nil {
                    Button(model.sheet.results.isEmpty ? "Start all checks" : "Continue") { model.startAll() }
                        .font(.headline)
                }
                if !model.sheet.results.isEmpty {
                    ShareLink("Share report", item: model.report)
                    Button("Clear results", role: .destructive) { isClearing = true }
                        .confirmationDialog("Clear all results?", isPresented: $isClearing) {
                            Button("Clear results", role: .destructive) { model.clear() }
                        }
                }
            } footer: {
                Text(model.sheet.summary + " Results stay on this screen and are cleared when you leave it.")
            }
            ForEach(CheckItem.Group.allCases, id: \.self) { group in
                let items = model.sheet.items.filter { $0.group == group }
                if !items.isEmpty {
                    Section(group.rawValue) {
                        ForEach(items) { item in
                            Button { model.start(item) } label: { CheckRow(item: item, result: model.sheet.results[item]) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            Section("What this can't check") {
                Text(limits)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Device Check")
    }
}

private struct CheckRow: View {
    let item: CheckItem
    let result: CheckResult?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(result.map { $0.note.isEmpty ? $0.label : "\($0.label). \($0.note)" } ?? "Not checked")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch result?.outcome {
        case .passed: "checkmark.circle.fill"
        case .problem: "exclamationmark.triangle.fill"
        case .couldNotTest: "questionmark.circle"
        case nil: "circle.dashed"
        }
    }
    private var color: Color {
        switch result?.outcome {
        case .passed: .green
        case .problem: .orange
        default: .secondary
        }
    }
}

/// Plain colors for finding bad pixels. A person moves between them; nothing
/// flashes, and nothing stays on for long.
enum TestColor: Int, CaseIterable {
    case black, white, red, green, blue, gray

    static let longest: Duration = .seconds(60)

    var color: Color {
        switch self {
        case .black: .black
        case .white: .white
        case .red: Color(red: 1, green: 0, blue: 0)
        case .green: Color(red: 0, green: 1, blue: 0)
        case .blue: Color(red: 0, green: 0, blue: 1)
        case .gray: Color(white: 0.5)
        }
    }
    var name: String { "\(self)".capitalized }
    var next: TestColor? { TestColor(rawValue: rawValue + 1) }
}
