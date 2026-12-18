import MossadCore
import SwiftUI

/// "You and Sam": where the two of you differ and match, each with what to do about it, then how the talk splits
/// between you and two numbers of your calls together.
struct PersonPairsView: View {
    let pairs: [PersonaPair]
    let talk: PersonPageData.Talk?
    let first: String

    private static let bar: CGFloat = 10
    private static let barGap: CGFloat = 2
    /// A part under this is not drawn: it would be a sliver.
    private static let least = 0.004

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.groupGap) {
            if !pairs.isEmpty {
                VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in row(pair) }
                }
            }
            if let share = talk?.share { split(share) }
            if !tiles.isEmpty { PersonFactTiles(facts: tiles) }
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }

    private func row(_ pair: PersonaPair) -> some View {
        let differs = pair.kind == .differs
        return HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: differs ? "notequal" : "equal")
                .font(.system(size: PersonPageMark.badgeSymbol, weight: .bold))
                .foregroundStyle(differs ? Palette.accent : Palette.ok)
                .frame(width: PersonPageMark.badge, height: PersonPageMark.badge)
                .background(differs ? Palette.accentTint : PersonPageMark.okTint, in: RoundedRectangle(cornerRadius: PersonPageMark.badgeRadius))
            VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                Text(pair.text)
                    .font(.system(size: Rhythm.readingSize, weight: .semibold)).lineSpacing(Rhythm.secondaryLineGap)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(pair.tip).secondaryText().foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textSelection(.enabled)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.row))
        .hairlineBorder(RoundedRectangle(cornerRadius: Radius.row))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PersonPageWords.pair(pair))
    }

    /// The owner's part, the person's part, and what the two did not say (others, in meetings together).
    private func split(_ share: PersonPageData.Two) -> some View {
        let you = min(1, max(0, share.you)), them = min(1, max(0, share.them)), rest = max(0, 1 - you - them)
        return VStack(alignment: .leading, spacing: Rhythm.pairGap) {
            GeometryReader { geo in
                let parts = [you, them, rest].filter { $0 > Self.least }
                let width = max(0, geo.size.width - Self.barGap * CGFloat(max(0, parts.count - 1)))
                HStack(spacing: Self.barGap) {
                    if you > Self.least { Rectangle().fill(PersonPageMark.you).frame(width: width * you) }
                    if them > Self.least { Rectangle().fill(Palette.accentFill).frame(width: width * them) }
                    if rest > Self.least { Rectangle().fill(Palette.fill).frame(width: width * rest) }
                }
            }
            .frame(height: Self.bar)
            .clipShape(Capsule())
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("You \(PersonPageData.Talk.percent(share.you))")
                Spacer(minLength: Space.s)
                Text("\(first) \(PersonPageData.Talk.percent(share.them))" + (talk?.caption.map { " \($0)" } ?? ""))
                    .multilineTextAlignment(.trailing)
            }
            .secondaryText().foregroundStyle(Palette.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(talk?.shareLine(first: first) ?? "You \(PersonPageData.Talk.percent(share.you)), \(first) \(PersonPageData.Talk.percent(share.them))")
    }

    private var tiles: [PersonFactTiles.Fact] {
        var out: [PersonFactTiles.Fact] = []
        if let cutIns = talk?.cutIns {
            let t = PersonPageWords.tile(cutIns, what: "cut-ins", unit: "per hour", first: first)
            out.append(.init(value: t.value, label: t.label, spoken: t.spoken))
        }
        if let questions = talk?.questions {
            let t = PersonPageWords.tile(questions, what: "questions", unit: "per call", first: first)
            out.append(.init(value: t.value, label: t.label, spoken: t.spoken))
        }
        return out
    }
}
