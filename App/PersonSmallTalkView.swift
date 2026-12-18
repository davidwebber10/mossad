import MossadCore
import SwiftUI

/// "Ask about the trip to Italy": a click makes it a point for the next time, and the prompt leaves.
struct PersonAskAboutRow: View {
    let asks: [SmallTalkFact]
    let ask: (SmallTalkFact) -> Void

    var body: some View {
        FlowLayout(spacing: Space.s) {
            ForEach(asks) { fact in
                if let about = fact.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !about.isEmpty {
                    Button { ask(fact) } label: {
                        Text("\(Text("Ask about").fontWeight(.semibold).foregroundStyle(Palette.accent)) \(about)")
                            .font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
                            .overlay { Capsule().strokeBorder(Palette.ring, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Add it to your points for next time")
                    .accessibilityLabel("Ask about \(about)")
                    .accessibilityHint("Adds it to your points for next time")
                }
            }
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }
}

/// "Small talk": what the person said about their life outside work, each line with the day and the moment it was
/// said. A click plays the moment; the owner can delete a line.
struct PersonSmallTalkView: View {
    @EnvironmentObject var controller: AppController
    let facts: [SmallTalkFact]
    let first: String
    let act: (PersonPageEdit) -> Void

    @State private var hovered: String?

    private static let symbol: CGFloat = 14
    private static let symbolColumn: CGFloat = 22
    /// The delete button's room, in the page's gutter: the time ends at the column's edge, as the lines do.
    private static let trash: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(facts) { fact in
                    row(fact)
                    if fact.id != facts.last?.id { Hairline() }
                }
            }
            PersonPageHint(text: "Only what \(first) said in a call. This list stays on your Mac.")
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }

    private func row(_ fact: SmallTalkFact) -> some View {
        let when = PersonPageWords.moment(day: fact.date, at: fact.pointer.at, now: Date(), calendar: .current)
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Button { open(fact) } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Image(systemName: PersonPageWords.symbol(fact.kind))
                        .font(.system(size: Self.symbol))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: Self.symbolColumn, alignment: .leading)
                        .accessibilityHidden(true)
                    Text(fact.text).readingText().foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Text(when).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.accent).monospacedDigit()
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Play the moment")
            .accessibilityLabel("\(fact.text) Said on \(when)")
            .accessibilityHint("Plays the moment")
            .accessibilityAction(named: "Delete") { act(.deletedFact(fact.id)) }
            Button { act(.deletedFact(fact.id)) } label: {
                Image(systemName: "trash").font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary)
                    .frame(width: Self.trash)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Delete this line. Mossad never makes it from that moment again.")
            .opacity(hovered == fact.id ? 1 : 0)
            // The row's own action deletes for VoiceOver; the hover button is for the pointer.
            .accessibilityHidden(true)
        }
        .padding(.vertical, Rhythm.itemGap)
        .onHover { inside in
            if inside { hovered = fact.id } else if hovered == fact.id { hovered = nil }
        }
        .contextMenu {
            Button("Play the Moment") { open(fact) }
            Button("Delete", systemImage: "trash", role: .destructive) { act(.deletedFact(fact.id)) }
        }
        // The row with its button is wider than the column by the button; the pointer stays in the row on its way there.
        .padding(.trailing, -(Self.trash + Space.s))
    }

    /// Through the app's own opener: a link that the app cannot open must not go to the system.
    private func open(_ fact: SmallTalkFact) {
        if let link = fact.pointer.link { _ = controller.openLink(link) }
    }
}
