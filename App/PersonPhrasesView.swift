import MossadCore
import SwiftUI

/// "Signature phrases": the words the person says much more often than the others, in quotes, larger for the ones
/// said most. A click finds the meetings where the person said it.
struct PersonPhrasesView: View {
    @EnvironmentObject var controller: AppController
    let phrases: [SignaturePhrase]
    let name: String
    let first: String

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
            FlowLayout(spacing: Space.s) {
                ForEach(Array(phrases.enumerated()), id: \.element.text) { rank, phrase in
                    Button { controller.showPhrase(phrase.text, of: name) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text("\u{201C}\(phrase.text)\u{201D}")
                                .font(.system(size: Self.size(rank: rank), weight: .semibold))
                                .foregroundStyle(Palette.ink)
                            Text("\(phrase.count)×")
                                .font(.system(size: Rhythm.secondarySize)).monospacedDigit()
                                .foregroundStyle(Palette.secondary)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
                        .background(PersonPageMark.youTint, in: RoundedRectangle(cornerRadius: Radius.row))
                        .contentShape(RoundedRectangle(cornerRadius: Radius.row))
                    }
                    .buttonStyle(.plain)
                    .help("Find the meetings where \(first) said it")
                    .accessibilityLabel(PersonPageWords.phrase(phrase))
                    .accessibilityHint("Finds the meetings where \(first) said it")
                }
            }
            .frame(maxWidth: Rhythm.measure, alignment: .leading)
            PersonPageHint(text: "The words \(first) says much more often than the other people in your meetings.")
        }
    }

    /// Three sizes: the first phrase, the next two, then the rest (`SignaturePhrases.weight`).
    private static func size(rank: Int) -> CGFloat {
        switch SignaturePhrases.weight(rank: rank) {
        case 1: Rhythm.ledeSize
        case 2: Rhythm.headingSize
        default: Rhythm.bodySize
        }
    }
}
