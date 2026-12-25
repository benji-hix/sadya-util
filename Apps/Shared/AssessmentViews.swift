import CableCore
import SwiftUI

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 14))
    }
}

struct ResultHeadline: View {
    let title: String
    let assessment: CableAssessment

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(assessment.headline)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            // Nothing plugged in means there is nothing to vouch for.
            if !assessment.findings.isEmpty {
                EvidenceBadge(evidence: assessment.evidence).accessibilityHidden(true)
                Text(assessment.evidence.meaning)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(assessment.evidence.label). \(assessment.evidence.meaning)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FindingRow: View {
    let finding: Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    heading
                    Spacer(minLength: 12)
                    EvidenceBadge(evidence: finding.evidence)
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading
                    EvidenceBadge(evidence: finding.evidence)
                }
            }
            Text(finding.detail)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(finding.title): \(finding.value)")
        .accessibilityValue("\(finding.evidence.label). \(finding.detail)")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(finding.title).font(.subheadline).foregroundStyle(.secondary)
            Text(finding.value).font(.headline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct FindingsCard: View {
    let findings: [Finding]

    var body: some View {
        if !findings.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(findings) { finding in
                    if finding.id != findings.first?.id { Divider() }
                    FindingRow(finding: finding)
                }
            }
            .card()
        }
    }
}

struct AdviceCard: View {
    let advice: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Try next").font(.headline)
            Text(advice).fixedSize(horizontal: false, vertical: true)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Two columns when there is room for two readable ones, otherwise one.
struct AdaptiveColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private var isWide: Bool { width >= 600 && !typeSize.isAccessibilitySize }

    var body: some View {
        // One layout that changes shape, so folding keeps the views' state.
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        layout {
            VStack(alignment: .leading, spacing: 20) { leading }.frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 20) { trailing }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: 1000)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Everything known about a saved cable.
struct RecordDetail: View {
    let record: CableRecord

    var body: some View {
        ScrollView {
            AdaptiveColumns {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Tested \(record.testedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ResultHeadline(title: "Result", assessment: record.assessment)
            } trailing: {
                FindingsCard(findings: record.assessment.findings)
                EvidenceKey()
            }
            .padding()
        }
        .sampleBanner()
        .navigationTitle(record.name)
    }
}

struct RecordRow: View {
    let record: CableRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.name).font(.headline)
            Text(record.assessment.headline)
            EvidenceBadge(evidence: record.assessment.evidence)
            Text(record.testedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}

struct NoticeText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .fixedSize(horizontal: false, vertical: true)
            .card()
    }
}
