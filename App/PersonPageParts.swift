import MossadCore
import SwiftUI

/// The marks that the groups of the person page's Overview share. Sizes of marks, not of text.
enum PersonPageMark {
    /// The owner's hue on this page: the ring on a dial, the owner's part of the talk bar, the phrase chips.
    static let you = Palette.speaker(10)
    static let youTint = you.opacity(0.16)
    static let okTint = Palette.ok.opacity(0.14)
    /// The square behind a small symbol: the tiles of the archetype and the rows of "You and".
    static let badge: CGFloat = 28
    static let badgeRadius: CGFloat = 8
    static let badgeSymbol: CGFloat = 14
}

/// The meetings of the last 26 weeks as bars, oldest first. A week with none is a stub.
struct PersonWeekBars: View {
    let pulse: PersonPulse
    let height: CGFloat
    var gap: CGFloat = 3

    private static let stub: CGFloat = 2
    private static let radius: CGFloat = 2

    var body: some View {
        HStack(alignment: .bottom, spacing: gap) {
            ForEach(Array(PersonPageWords.barHeights(pulse.weeks).enumerated()), id: \.offset) { _, part in
                RoundedRectangle(cornerRadius: Self.radius)
                    .fill(part > 0 ? Palette.accentFill : Palette.bar)
                    .frame(height: max(Self.stub, height * part))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PersonPageWords.weeks(pulse))
    }
}

/// Facts side by side under a hairline: a figure over a quiet word.
struct PersonFactTiles: View {
    struct Fact {
        let value: String
        let label: String
        /// What VoiceOver says, when the figure alone does not read well.
        var spoken: String?
    }

    let facts: [Fact]

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                    Text(fact.value)
                        .font(.system(size: Rhythm.figureSize, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(fact.label).secondaryText().foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Rhythm.itemGap)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Hairline() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(fact.spoken ?? "\(fact.value), \(fact.label)")
            }
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }
}

/// The quiet line under a group that says where its content comes from.
struct PersonPageHint: View {
    let text: String

    var body: some View {
        Text(text).secondaryText().foregroundStyle(Palette.secondary)
            .frame(maxWidth: Rhythm.measure, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Help text only when there is some: an empty tooltip is still a tooltip.
    @ViewBuilder
    func help(optional text: String?) -> some View {
        if let text, !text.isEmpty { help(text) } else { self }
    }
}

/// In place of a part the owner called not right, while nothing is saved yet (`PersonPageUndo`).
struct PersonUndoLine: View {
    let undo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("Marked not right.").foregroundStyle(Palette.tertiary)
            Button("Undo", action: undo)
                .buttonStyle(SettingsTextButtonStyle(color: Palette.accent, weight: .semibold))
                .help("Keep it. Nothing was saved yet.")
        }
        .font(.system(size: Rhythm.secondarySize))
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Where the preview's scroll hook finds a part (`MOSSAD_PERSON_SCROLL`): a line at the part's top.
    func scrollMark(_ part: PersonPagePart) -> some View {
        background(alignment: .top) { Color.clear.frame(height: 0).id(part) }
    }
}
