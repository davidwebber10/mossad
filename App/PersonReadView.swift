import MossadCore
import SwiftUI

/// "The coach's read" of a person: the headline, then each section's points as reading text. Under a point: what
/// to try, in the owner's words, and how often Mossad saw it, which opens the moments it stands on.
struct PersonReadView: View {
    let page: PersonPageData
    let read: PersonBrief
    /// The "Not right" clicks that wait: each shows one line with Undo in its place.
    let undo: PersonPageUndo
    let act: (PersonPageEdit) -> Void
    let takeBack: (PersonPageEdit) -> Void

    private var headline: String { read.headline.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.groupGap) {
            if !headline.isEmpty, undo.headlineMarked(in: read) {
                PersonUndoLine { takeBack(.notRight(point: PersonBrief.Point.id(of: read.headline))) }
            } else if !headline.isEmpty {
                VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                    Text(headline)
                        .font(.system(size: Rhythm.ledeSize, weight: .medium)).lineSpacing(Rhythm.readingLineGap)
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: Rhythm.measure, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    PersonReadProof(detail: page.headlineDetail, source: PersonPageWords.readSource(read, now: Date(), calendar: .current),
                                    notRight: { act(.notRight(point: PersonBrief.Point.id(of: read.headline))) })
                }
            }
            ForEach(read.sections, id: \.title) { section in
                // An advice point that rests on a marked point goes with it, and a section of such points too.
                let points = section.points.filter { undo.state(of: $0, in: read) != .hidden }
                if !points.isEmpty {
                    VStack(alignment: .leading, spacing: Rhythm.blockGap) {
                        Text(section.title).sectionLabel().accessibilityAddTraits(.isHeader)
                        ForEach(points, id: \.text) { point in
                            let edit = PersonPageEdit.notRight(point: PersonPageData.id(of: point))
                            if undo.state(of: point, in: read) == .marked {
                                PersonUndoLine { takeBack(edit) }
                            } else {
                                PersonReadPoint(point: point, detail: page.detail(of: point), notRight: { act(edit) })
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One point of the read: one or two sentences at the measure, never a one-line row.
private struct PersonReadPoint: View {
    let point: PersonBrief.Point
    let detail: PersonPageData.PointDetail?
    let notRight: () -> Void

    private var say: String? {
        let words = point.say?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return words.isEmpty ? nil : words
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.pairGap) {
            Text(point.text)
                .readingText()
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: Rhythm.measure, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let say {
                // The owner's own words to say: in quotes, so they read as speech.
                Text("\(Text("Try:").fontWeight(.medium)) \u{201C}\(say)\u{201D}")
                    .secondaryText()
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: Rhythm.measure, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            PersonReadProof(detail: detail, source: nil, notRight: notRight)
        }
    }
}

/// The quiet line under the headline or a point: "Seen in 6 of 30 calls", which opens the moments, and "Not right".
private struct PersonReadProof: View {
    @EnvironmentObject var controller: AppController
    let detail: PersonPageData.PointDetail?
    /// "From 30 calls · updated Dec 3", under the headline.
    let source: String?
    let notRight: () -> Void

    @State private var open = false

    private static let chevron: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
            FlowLayout(spacing: Space.m) {
                if let label = PersonPageWords.proofLabel(detail) {
                    if detail?.proofs.isEmpty ?? true {
                        Text(label).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.tertiary)
                    } else {
                        Button { withAnimation(.smooth(duration: 0.2)) { open.toggle() } } label: {
                            HStack(spacing: Space.xs) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: Self.chevron, weight: .semibold))
                                    .rotationEffect(.degrees(open ? 90 : 0))
                                    .accessibilityHidden(true)
                                Text(label)
                            }
                        }
                        .buttonStyle(SettingsTextButtonStyle(color: Palette.tertiary))
                        .help(open ? "Hide the moments" : "Show the moments this stands on")
                        .accessibilityLabel(label)
                        .accessibilityValue(open ? "Moments shown" : "Moments hidden")
                        .accessibilityHint("Shows the moments this stands on")
                    }
                }
                if let source {
                    Text(source).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.tertiary)
                }
                Button("Not right", action: notRight)
                    .buttonStyle(SettingsTextButtonStyle(color: Palette.tertiary))
                    .help("Mossad takes this away and never writes it again. You can undo it for a few seconds, while this page is open.")
            }
            if open, let proofs = detail?.proofs, !proofs.isEmpty {
                VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                    ForEach(proofs) { proof in row(proof) }
                }
                .padding(.leading, Space.m)
                .overlay(alignment: .leading) { Hairline(axis: .vertical) }
                .transition(.opacity)
            }
        }
    }

    /// The day and the time in the recording, then the words: one link that plays the moment.
    @ViewBuilder
    private func row(_ proof: PersonPageData.Proof) -> some View {
        let when = PersonPageWords.moment(day: proof.day, at: proof.at, now: Date(), calendar: .current)
        let line = HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(when).foregroundStyle(proof.link == nil ? Palette.tertiary : Palette.accent).monospacedDigit()
                .fixedSize()
            Text("\u{201C}\(proof.words)\u{201D}").foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .secondaryText()
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
        if let link = proof.link {
            // Through the app's own opener: a link that the app cannot open must not go to the system.
            Button { _ = controller.openLink(link) } label: { line.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Play the moment")
                .accessibilityLabel("\(when). \(proof.words)")
                .accessibilityHint("Plays the moment")
        } else {
            line.accessibilityElement(children: .combine)
        }
    }
}
