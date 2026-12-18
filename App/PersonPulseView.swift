import MossadCore
import SwiftUI

/// "Pulse": the rhythm of the meetings with the person. The state in words, the last 26 weeks as bars with the
/// months under them, and up to three facts. A click on the bars opens the person's Meetings tab.
struct PersonPulseView: View {
    let pulse: PersonPulse
    let openMeetings: () -> Void

    private static let bars: CGFloat = 56
    private static let barGap: CGFloat = 4
    private static let stateDot: CGFloat = 7

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.groupGap) {
            VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                if let words = pulse.stateWords { state(words) }
                VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                    Button(action: openMeetings) {
                        PersonWeekBars(pulse: pulse, height: Self.bars, gap: Self.barGap).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("See the meetings")
                    .accessibilityHint("Opens the Meetings tab")
                    axis
                }
            }
            let facts = pulse.facts()
            if !facts.isEmpty {
                PersonFactTiles(facts: facts.map { .init(value: $0.value, label: $0.label) })
            }
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }

    /// "In rhythm · 11 weeks in a row" in the color of its state: a quiet time is not an error, so it is quiet.
    private func state(_ words: String) -> some View {
        let inRhythm: Bool = if case .inRhythm = pulse.state { true } else { false }
        return HStack(spacing: Space.s) {
            Circle().fill(inRhythm ? Palette.ok : Palette.tertiaryMark).frame(width: Self.stateDot, height: Self.stateDot)
                .accessibilityHidden(true)
            Text(words).font(.system(size: Rhythm.secondarySize, weight: .semibold))
                .foregroundStyle(inRhythm ? Palette.okText : Palette.secondary)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
        .background(inRhythm ? PersonPageMark.okTint : Palette.fill, in: Capsule())
        // The bars say the state with the count.
        .accessibilityHidden(true)
    }

    /// Each month's name under the first bar of a week that starts in it.
    private var axis: some View {
        let labels = Dictionary(PersonPageWords.axis(pulse.monthLabels()).map { ($0.index, $0.text) }, uniquingKeysWith: { a, _ in a })
        return HStack(alignment: .top, spacing: Self.barGap) {
            ForEach(pulse.weeks.indices, id: \.self) { index in
                // A cell as wide as its bar; the name runs on over the cells after it. At the end it has no cells
                // after it, so it ends at its bar and stays in the column.
                Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                    .overlay(alignment: index >= pulse.weeks.count - 2 ? .topTrailing : .topLeading) {
                        if let text = labels[index] {
                            Text(text).font(.system(size: Rhythm.noteSize)).foregroundStyle(Palette.tertiary).fixedSize()
                        }
                    }
            }
        }
        .frame(height: Rhythm.noteSize + Rhythm.pairGap, alignment: .top)
        .accessibilityHidden(true)
    }
}
