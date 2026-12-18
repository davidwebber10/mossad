import MossadCore
import SwiftUI

/// "How Sam works": the archetype with its symbol, its line, the habits behind it, and what works and what does
/// not. A chip of a counted habit opens the Knowledge tab at it; a chip from the person's read opens its moment,
/// and is plain text with none. The owner can call it not right or give it a name.
struct PersonArchetypeCard: View {
    let archetype: PersonaArchetype
    let chips: [PersonPageData.Chip]
    let calls: Int?
    let first: String
    /// Opens the Knowledge tab, at a trait when it has one.
    let openKnowledge: (String?) -> Void
    let openMoment: (URL) -> Void
    let act: (PersonPageEdit) -> Void

    @State private var renaming = false

    private static let glyph: CGFloat = 44
    private static let glyphSymbol: CGFloat = 22
    /// The room each side needs before the tiles go under the words. Ideal widths only: a least width on both
    /// sides of a row makes the row wider than its room.
    private static let leadWidth = Rhythm.measure / 2
    private static let tilesWidth = Rhythm.measure * 0.4

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.xl) {
                lead.frame(idealWidth: Self.leadWidth, maxWidth: .infinity, alignment: .leading)
                tiles.frame(idealWidth: Self.tilesWidth, maxWidth: Self.leadWidth)
            }
            VStack(alignment: .leading, spacing: Rhythm.groupGap) {
                lead
                tiles
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.card).fill(Palette.surface)
            RoundedRectangle(cornerRadius: Radius.card)
                .fill(LinearGradient(colors: [Palette.accentTint, PersonPageMark.youTint], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .hairlineBorder(RoundedRectangle(cornerRadius: Radius.card))
    }

    // MARK: The name, the line, the habits

    private var lead: some View {
        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
            Text("How \(first) works").sectionLabel().accessibilityAddTraits(.isHeader)
            HStack(alignment: .center, spacing: Space.m) {
                Image(systemName: archetype.symbol)
                    .font(.system(size: Self.glyphSymbol, weight: .semibold))
                    .foregroundStyle(Palette.onAccent)
                    .frame(width: Self.glyph, height: Self.glyph)
                    .background(Palette.accentFill, in: RoundedRectangle(cornerRadius: Radius.row))
                    .accessibilityHidden(true)
                Text(archetype.name)
                    .font(.system(size: Rhythm.displaySize, weight: .bold)).tracking(Rhythm.displaySize * -0.02)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(archetype.line)
                .font(.system(size: Rhythm.leadSize)).lineSpacing(Rhythm.readingLineGap)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !chips.isEmpty {
                FlowLayout(spacing: Space.s) {
                    ForEach(chips) { chip in
                        if let open = open(chip) {
                            Button(action: open) { chipLabel(chip) }
                                .buttonStyle(.plain)
                                .help(chip.link == nil ? "See the moments behind this habit" : "Open the moment behind this")
                                .accessibilityLabel(spoken(chip))
                                .accessibilityHint(chip.link == nil ? "Opens Knowledge at this habit" : "Opens the moment behind this")
                        } else {
                            chipLabel(chip).accessibilityElement(children: .ignore).accessibilityLabel(spoken(chip))
                        }
                    }
                }
                .padding(.top, Space.xs)
            }
            actions.padding(.top, Space.xs)
        }
    }

    /// A counted habit opens the Knowledge tab; a chip from the read opens its moment, when it has one.
    private func open(_ chip: PersonPageData.Chip) -> (() -> Void)? {
        if let link = chip.link { return { openMoment(link) } }
        return chip.calls == nil ? nil : { openKnowledge(chip.id) }
    }

    private func spoken(_ chip: PersonPageData.Chip) -> String {
        chip.callsText.map { "\(chip.words), \($0)" } ?? chip.words
    }

    private func chipLabel(_ chip: PersonPageData.Chip) -> some View {
        HStack(spacing: Space.xs) {
            Text(chip.words).foregroundStyle(Palette.ink)
            if let calls = chip.callsText {
                Text(calls).foregroundStyle(Palette.secondary).monospacedDigit()
            }
        }
        .font(.system(size: Rhythm.secondarySize))
        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
        .background(Palette.fill, in: Capsule())
        .contentShape(Capsule())
    }

    /// "From 14 calls. See the moments · Not right · Rename…" The moments of an archetype from the read are the
    /// read's own, under the card: it has no "See the moments".
    private var actions: some View {
        FlowLayout(spacing: Space.s) {
            if let from = PersonPageWords.fromCalls(calls) {
                Text(from).font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary)
            }
            if !archetype.fromRead {
                Button("See the moments") { openKnowledge(nil) }
                    .buttonStyle(Self.quiet)
                    .help("What Mossad saw in the calls with \(first)")
            }
            Button("Not right") { act(.archetypeRefused) }
                .buttonStyle(Self.quiet)
                .help("This does not fit \(first). Mossad takes it away and never uses this name for \(first) again. You can undo it for a few seconds, while this page is open.")
            Button("Rename…") { renaming = true }
                .buttonStyle(Self.quiet)
                .help("Give it your own name. Mossad keeps your name.")
                .popover(isPresented: $renaming, arrowEdge: .bottom) {
                    ArchetypeRename(current: archetype.name, save: { typed in
                        renaming = false
                        act(.archetypeRenamed(typed))
                    }, cancel: { renaming = false })
                }
        }
    }

    /// On each button, not on the row: the popover's own buttons keep the system's style.
    private static let quiet = SettingsTextButtonStyle(color: Palette.accent)

    // MARK: Superpower and Kryptonite

    /// One tile when the other has no words.
    @ViewBuilder
    private var tiles: some View {
        let superpower = archetype.superpower.trimmingCharacters(in: .whitespacesAndNewlines)
        let kryptonite = archetype.kryptonite.trimmingCharacters(in: .whitespacesAndNewlines)
        if !superpower.isEmpty || !kryptonite.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                if !superpower.isEmpty {
                    tile("Superpower", superpower, symbol: "bolt.fill", color: Palette.ok, tint: PersonPageMark.okTint)
                }
                if !kryptonite.isEmpty {
                    tile("Kryptonite", kryptonite, symbol: "exclamationmark.triangle", color: Palette.accent, tint: Palette.accentTint)
                }
            }
        }
    }

    private func tile(_ label: String, _ text: String, symbol: String, color: Color, tint: Color) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: symbol)
                .font(.system(size: PersonPageMark.badgeSymbol, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: PersonPageMark.badge, height: PersonPageMark.badge)
                .background(tint, in: RoundedRectangle(cornerRadius: PersonPageMark.badgeRadius))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                Text(label).sectionLabel()
                Text(text)
                    .font(.system(size: Rhythm.readingSize, weight: .semibold)).lineSpacing(Rhythm.secondaryLineGap)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.row))
        .hairlineBorder(RoundedRectangle(cornerRadius: Radius.row))
        .accessibilityElement(children: .combine)
    }
}

/// The owner's own name for an archetype: one field.
private struct ArchetypeRename: View {
    let current: String
    let save: (String) -> Void
    let cancel: () -> Void
    @State private var text = ""

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.rowGap) {
            Text("Your name for it").font(.system(size: Rhythm.bodySize, weight: .semibold))
            TextField("Name", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(done)
            Text("Mossad keeps your name and writes no other one over it.")
                .font(.system(size: Rhythm.noteSize)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Rename", action: done)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(typed.isEmpty || typed == current)
            }
        }
        .padding(Space.l)
        .frame(width: Detail.labelColumn * 2)
        .onAppear { text = current }
    }

    private func done() {
        guard !typed.isEmpty, typed != current else { return }
        save(typed)
    }
}
