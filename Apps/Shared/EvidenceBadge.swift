import CableCore
import SwiftUI

extension Evidence {
    var symbol: String {
        switch self {
        case .read: "checkmark.circle.fill"
        case .measured: "stopwatch.fill"
        case .inferred: "lightbulb.fill"
        case .unknown: "questionmark.circle"
        }
    }
    var color: Color {
        switch self {
        case .read: .green
        case .measured: .blue
        case .inferred: .orange
        case .unknown: .secondary
        }
    }
    var meaning: String {
        switch self {
        case .read: "Reported by the Mac's port or the cable's own chip."
        case .measured: "Timed by moving data through the cable."
        case .inferred: "Worked out from other facts. It could be wrong."
        case .unknown: "Nothing available says either way."
        }
    }
}

/// How a value is known. The word and symbol carry the meaning; color only helps.
struct EvidenceBadge: View {
    let evidence: Evidence

    var body: some View {
        Label {
            Text(evidence.label).foregroundStyle(.primary)
        } icon: {
            Image(systemName: evidence.symbol).foregroundStyle(evidence.color)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: .capsule)
        .help(evidence.meaning)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(evidence.label). \(evidence.meaning)")
    }
}

/// Explains the four labels.
struct EvidenceKey: View {
    var body: some View {
        DisclosureGroup("What the labels mean") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Evidence.allCases, id: \.self) { evidence in
                    VStack(alignment: .leading, spacing: 3) {
                        EvidenceBadge(evidence: evidence).accessibilityHidden(true)
                        Text(evidence.meaning).font(.callout).foregroundStyle(.secondary)
                            .accessibilityLabel("\(evidence.label). \(evidence.meaning)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .font(.callout)
    }
}
