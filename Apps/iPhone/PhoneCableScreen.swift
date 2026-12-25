import CableCore
import SwiftUI

struct PhoneCableScreen: View {
    let model: PhoneCableModel

    var body: some View {
        ScrollView {
            AdaptiveColumns {
                ConnectionCard(model: model)
                if let notice = model.notice { NoticeText(text: notice) }
                result
            } trailing: {
                if let current { FindingsCard(findings: current.findings) }
                savedCables
                Text("iPhone apps can't read a cable themselves. Your Mac reads the cable, and this iPhone is the other end of the test.")
                    .font(.callout).foregroundStyle(.secondary)
                if current != nil { EvidenceKey() }
            }
            .padding()
        }
        .sampleBanner()
        .navigationTitle("Cable Tester")
        .navigationDestination(for: CableRecord.self) { RecordDetail(record: $0).navigationBarTitleDisplayMode(.inline) }
    }

    private var isLive: Bool { model.connection == .connected || model.connection == .testing }
    private var current: CableAssessment? { model.received?.library.current }

    @ViewBuilder private var result: some View {
        if let current, let received = model.received {
            VStack(alignment: .leading, spacing: 6) {
                ResultHeadline(title: isLive ? "This cable" : "Last result", assessment: current)
                Text("From your Mac, \(received.at.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if isLive, let advice = current.advice { AdviceCard(advice: advice) }
        }
    }

    @ViewBuilder private var savedCables: some View {
        if let records = model.received?.library.records, !records.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Saved cables").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(records) { record in
                    Divider()
                    NavigationLink(value: record) {
                        HStack {
                            RecordRow(record: record)
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

private struct ConnectionCard: View {
    let model: PhoneCableModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.connection {
            case .waiting:
                title("Waiting for your Mac", "cable.connector")
                Text("1. Connect this iPhone to your Mac with the USB\u{2011}C cable you want to test.")
                Text("2. Open Sadya Util on the Mac.")
                Text("Keep this app open.").foregroundStyle(.secondary)
            case .connected:
                title("Connected to your Mac", "checkmark.circle.fill", color: .green)
                Text("Choose Run speed test on the Mac to time this cable. Keep this app open.")
            case .testing:
                title("Testing", "stopwatch")
                ProgressView().accessibilityLabel("Test running")
                Text("Leave the cable plugged in and keep this app open.")
            case .failed:
                title("Can't listen for your Mac", "exclamationmark.triangle")
                Text("Sadya Util couldn't get ready for a test. Try again, or close the app and reopen it.")
                Button("Try again") { Task { await model.retry() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Color("AccentFill"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private func title(_ text: String, _ symbol: String, color: Color = .accentColor) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}
