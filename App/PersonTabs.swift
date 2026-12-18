import MossadCore
import SwiftUI

/// The person page's Overview, drawn from `PersonPageData` alone: the points for next time, how the person works,
/// the coach's read, the style dials, the two of you, small talk, phrases, and the pulse; then their numbers. A
/// part with nothing to show is not there. The owner's own page has the numbers and who they meet with most.
struct PersonOverviewTab: View {
    @EnvironmentObject var controller: AppController
    let profile: VoiceProfile
    let stats: PersonStats
    let relation: PersonRelation?
    /// What the page shows of the person. Nil while it is made, and for a name that is no saved person.
    let page: PersonPageData?
    let select: (String) -> Void
    /// Opens the Knowledge tab, at a trait when it has one.
    let openKnowledge: (String?) -> Void
    let openMeetings: () -> Void
    /// The "Not right" clicks that wait for Undo: nothing of them is saved yet.
    var undo = PersonPageUndo()
    /// A click of the owner that changes the page.
    let act: (PersonPageEdit) -> Void
    /// Undo of a click that waits.
    var takeBack: (PersonPageEdit) -> Void = { _ in }

    private var first: String { page?.first ?? PersonNames.first(profile.name) }
    private var personID: String? { page?.person ?? controller.personID(of: profile.name) }
    /// A colleague must not read the coach's read or the small talk on a shared screen.
    private var covered: Bool { controller.personaCovered(personID) }

    /// The label on the first baseline of its content, kept once.
    private static let ledeOffset = Rhythm.labelOffset(toContent: Rhythm.ledeSize, weight: .medium)
    private static let undoOffset = Rhythm.labelOffset(toContent: Rhythm.secondarySize)

    /// In the page's order: how they work, what to bring next time, the coach's read, the style, the two of you,
    /// small talk, phrases, the pulse, then the numbers.
    var body: some View {
        LabelColumnStack(spacing: Rhythm.sectionGap) {
            if !profile.isOwner, let page, !covered { archetype(page) }
            if !profile.isOwner, let personID {
                VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                    PersonNextTimeSection(personID: personID, name: profile.name, inColumn: true)
                    if let page, !covered, !page.askAbout.isEmpty {
                        LabelColumn(label: "") {
                            PersonAskAboutRow(asks: page.askAbout) { fact in
                                controller.addAskAbout(fact, person: personID, name: profile.name)
                                act(.askedAbout(fact.id))
                            }
                        }
                    }
                }
            }
            if !profile.isOwner, let page { parts(page) }
            LabelColumn(label: "By the numbers") {
                FigureRow(figures: [
                    (stats.totalTalk > 0 ? talkText(stats.totalTalk) : "None", profile.isOwner ? "total talk time" : "\(first) talking"),
                    (stats.averageShare.map(percent) ?? "None", "average talk share"),
                    ("\(stats.actionItems.count)", "action items"),
                    (stats.firstHeard.map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "None", "first heard"),
                ])
            }
            .scrollMark(.numbers)
            if !profile.isOwner, let r = relation, r.calls > 0 {
                LabelColumn(label: "Together") {
                    FigureRow(figures: [
                        (r.usualSlot.map(slotText) ?? "None", "usual time"),
                        (r.oneOnOne?.share.map(percent) ?? "None", "your talk share one to one"),
                        (r.group?.share.map(percent) ?? "None", "your talk share in groups"),
                        ("\(r.myCommitments.filter { $0.done == nil }.count)", "open tasks for \(first)"),
                    ])
                }
                if !r.topics.isEmpty {
                    LabelColumn(label: "Topics", labelTopPadding: 4) {
                        FlowLayout(spacing: 6) {
                            ForEach(r.topics, id: \.self) { t in
                                Button { controller.showTag(t) } label: { TagChip(text: t) }
                                    .buttonStyle(.plain)
                                    .help("Meetings about \(t)")
                            }
                        }
                        .frame(maxWidth: Rhythm.measure, alignment: .leading)
                    }
                }
            }
            if !stats.oftenWith.isEmpty {
                LabelColumn(label: "Often with") { oftenWith }
            }
        }
    }

    // MARK: The parts from the page's data

    /// "How Sam works", first on the page. While its "Not right" waits, one line with Undo stands in its place.
    @ViewBuilder
    private func archetype(_ page: PersonPageData) -> some View {
        if let archetype = page.archetype {
            if undo.archetypeMarked {
                LabelColumn(label: "How \(first) works", labelTopPadding: Self.undoOffset) { PersonUndoLine { takeBack(.archetypeRefused) } }
            } else {
                PersonArchetypeCard(archetype: archetype, chips: page.archetypeChips, calls: page.archetypeCalls, first: first,
                                    openKnowledge: openKnowledge, openMoment: { _ = controller.openLink($0) }, act: act)
            }
        }
    }

    /// The parts after "Next time I see". The cover takes the coach's read in each of its forms, the small talk,
    /// and the signature phrases (the person's own words, on a screen that the person may see); the pulse and the
    /// numbers stay.
    @ViewBuilder
    private func parts(_ page: PersonPageData) -> some View {
        if covered {
            if let label = page.coverLabel {
                LabelColumn(label: label) { PersonaCoverRow(what: label) { controller.uncover(personID) } }
                    .scrollMark(.read)
            }
        } else {
            if let read = page.read {
                LabelColumn(label: "The coach’s read", labelTopPadding: undo.headlineMarked(in: read) ? Self.undoOffset : Self.ledeOffset) {
                    PersonReadView(page: page, read: read, undo: undo, act: act, takeBack: takeBack)
                }
                .scrollMark(.read)
            } else if let line = PersonPageWords.readLine(page, waitsInSettings: controller.personReadWait != nil && controller.personReadProgress == nil) {
                LabelColumn(label: "The coach’s read") { inPlaceOfRead(line.text, settings: line.settings, button: line.button) }
                    .scrollMark(.read)
            }
            if !page.dials.isEmpty {
                LabelColumn(label: "Style", labelTopPadding: Space.xs) {
                    PersonDialsView(dials: page.dials, first: first, openKnowledge: openKnowledge, openMoment: { _ = controller.openLink($0) })
                }
                .scrollMark(.style)
            }
        }
        let pairs = covered ? [] : page.pairs
        if !pairs.isEmpty || !(page.talk?.isEmpty ?? true) {
            LabelColumn(label: "You and \(first)", labelTopPadding: pairs.isEmpty ? 0 : Space.m + Rhythm.readingLabelOffset) {
                PersonPairsView(pairs: pairs, talk: page.talk, first: first)
            }
            .scrollMark(.pairs)
        }
        if !covered, !page.smallTalk.isEmpty {
            LabelColumn(label: "Small talk", labelTopPadding: Rhythm.itemGap + Rhythm.readingLabelOffset) {
                PersonSmallTalkView(facts: page.smallTalk, first: first, act: act)
            }
            .scrollMark(.smallTalk)
        }
        if !covered, !page.phrases.isEmpty {
            LabelColumn(label: "Signature phrases", labelTopPadding: Space.xs + Self.ledeOffset) {
                PersonPhrasesView(phrases: page.phrases, name: page.name, first: first)
            }
            .scrollMark(.phrases)
        }
        if let pulse = page.pulse {
            LabelColumn(label: "Pulse", labelTopPadding: Space.xs) {
                PersonPulseView(pulse: pulse, openMeetings: openMeetings)
            }
            .scrollMark(.pulse)
        }
    }

    /// The one line where the person has no read yet. It never says a cost and has no button that starts one.
    /// `button`: the line itself opens Settings › Coach, where the owner's yes is.
    @ViewBuilder
    private func inPlaceOfRead(_ text: String, settings: Bool, button: Bool) -> some View {
        if button {
            Button(text) { controller.openCoachSettings() }
                .buttonStyle(SettingsTextButtonStyle(color: Palette.accent))
                .help("Open Settings › Coach")
                .frame(maxWidth: Rhythm.measure, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                Text(text)
                    .font(.system(size: Rhythm.bodySize)).lineSpacing(Rhythm.secondaryLineGap)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: Rhythm.measure, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if settings {
                    Button("Open Settings › Coach") { controller.openCoachSettings() }
                        .buttonStyle(SettingsTextButtonStyle(color: Palette.accent))
                }
            }
        }
    }

    /// "Dana Lee 5 · Sam Park 4": names in ink as buttons, the counts quiet.
    private var oftenWith: some View {
        FlowLayout(spacing: 0) {
            ForEach(Array(stats.oftenWith.prefix(8).enumerated()), id: \.element.name) { i, co in
                HStack(spacing: 0) {
                    if i > 0 { Text(" · ").foregroundStyle(Palette.secondary) }
                    Button(co.name) { select(co.name) }.buttonStyle(.plain).foregroundStyle(Palette.ink)
                    Text(" \(co.meetings)").foregroundStyle(Palette.secondary).monospacedDigit()
                }
            }
        }
        .readingText()
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }

    private func slotText(_ s: PersonRelation.Slot) -> String {
        let day = Calendar.current.shortWeekdaySymbols[s.weekday - 1]
        let time = Calendar.current.date(bySettingHour: s.hour, minute: 0, second: 0, of: Date()).map { $0.formatted(.dateTime.hour()) } ?? "\(s.hour)"
        return "\(day) \(time)"
    }
}

/// What the coach knows about the person: what the owner confirmed, how they think with each trait's confidence,
/// and what the owner blocked for good, with Undo. A link from the Overview marks its trait.
struct PersonKnowledgeTab: View {
    @EnvironmentObject var controller: AppController
    let profile: VoiceProfile
    let calls: Int
    /// The trait a link from the Overview came for.
    var marked: String?

    private var first: String { PersonNames.first(profile.name) }
    private var personID: String? { controller.personID(of: profile.name) }
    private var read: PersonaSummary? { controller.persona(of: profile.name) }
    private var keepsRead: Bool { controller.keepsRead(profile.name) }

    /// What the owner confirmed about this person on a card, by the person's id; by the label of the coach's note
    /// when the people store is off.
    private var confirmed: [CoachFact] {
        let coach = controller.visibleCoachProfile, saved = controller.personaPeople
        let byID = saved.id(of: profile.name).map { coach.learnings(about: $0, people: saved) } ?? []
        return byID.isEmpty ? coach.learnings(named: profile.name) : byID
    }

    /// "Never again" on a card about this person.
    private var blocked: [FindingAnswer] {
        guard let personID else { return [] }
        let saved = controller.personaPeople
        return controller.visibleCoachProfile.neverAgain.filter { a in a.person.map { saved.canonical($0) == personID || $0 == personID } ?? false }
    }

    var body: some View {
        LabelColumnStack(spacing: Rhythm.sectionGap) {
            if controller.personaCovered(personID), read != nil {
                LabelColumn(label: "How they think") { PersonaCoverRow { controller.uncover(personID) } }
            } else if confirmed.isEmpty, read?.traits.isEmpty ?? true, blocked.isEmpty {
                EmptyState(symbol: "brain", title: "Nothing known yet",
                           message: keepsRead ? PersonaCard.needsMore(first: first, calls: calls) : "You keep no read on \(first). The coach learns nothing about them.",
                           action: keepsRead || personID == nil || !controller.personasOn ? nil : ("Keep a read", { controller.setKeepsRead(profile.name, true) }))
                    .frame(maxWidth: .infinity).padding(.top, Space.xl)
            } else {
                if !confirmed.isEmpty {
                    LabelColumn(label: "You confirmed") {
                        VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                            ForEach(confirmed) { fact in
                                Label { Text(fact.text).fixedSize(horizontal: false, vertical: true) } icon: {
                                    Image(systemName: "checkmark").font(.system(size: Rhythm.noteSize, weight: .semibold)).foregroundStyle(Palette.okText)
                                }
                                .font(.system(size: Rhythm.bodySize)).foregroundStyle(Palette.ink)
                            }
                        }
                    }
                }
                if let read, !read.traits.isEmpty {
                    PersonaTraitsView(read: read, date: { id in controller.meetings.first { $0.id == id }?.start }, marked: marked)
                } else if keepsRead {
                    LabelColumn(label: "How they think") {
                        Text(PersonaCard.needsMore(first: first, calls: calls))
                            .font(.system(size: Rhythm.bodySize)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !blocked.isEmpty {
                    LabelColumn(label: "Never again") {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(blocked) { a in
                                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                    Text(a.text).font(.system(size: Rhythm.bodySize)).foregroundStyle(Palette.ink)
                                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                                    Button("Undo") { controller.allowFindingAgain(a.id) }
                                        .buttonStyle(SettingsTextButtonStyle(color: Palette.accent, weight: .semibold))
                                        .accessibilityLabel("Undo never again: \(a.text)")
                                }
                                .padding(.vertical, 6)
                            }
                        }
                        .frame(maxWidth: Rhythm.measure, alignment: .leading)
                    }
                }
            }
            LabelColumn(label: "") {
                Button("All the coach knows") { controller.open(coach: .knowledge) }
                    .buttonStyle(SettingsTextButtonStyle(color: Palette.accent))
            }
        }
    }
}

/// The voice samples Mossad keeps for the person, where each came from, and the promise that they stay on this Mac.
struct PersonVoiceTab: View {
    @EnvironmentObject var controller: AppController
    let profile: VoiceProfile
    let deleteAll: () -> Void

    private var first: String { PersonNames.first(profile.name) }

    /// The samples with where they came from, newest first; nil when the samples' file is not there.
    private var samples: [VoiceSample]? {
        controller.voiceSamples(of: profile)?.sorted { ($0.recorded ?? $0.learned) > ($1.recorded ?? $1.learned) }
    }

    var body: some View {
        LabelColumnStack(spacing: Rhythm.sectionGap) {
            let list = samples
            if profile.embeddings.isEmpty, list?.isEmpty ?? true {
                EmptyState(symbol: "waveform", title: "No voice sample yet",
                           message: "Name \(first)’s voice in a meeting and Mossad recognizes it in later calls.")
                    .frame(maxWidth: .infinity).padding(.top, Space.xl)
            } else {
                LabelColumn(label: "Voice samples") {
                    VStack(alignment: .leading, spacing: Rhythm.itemGap) {
                        Text("\(profile.embeddings.count) \(profile.embeddings.count == 1 ? "sample" : "samples"). Mossad recognizes \(profile.isOwner ? "you" : first) by voice in later calls.")
                            .font(.system(size: Rhythm.bodySize)).foregroundStyle(Palette.ink)
                        if let list, !list.isEmpty { rows(list) }
                    }
                }
            }
            LabelColumn(label: "Privacy") {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        IconImage(.lock, size: 12)
                        Text("Voice fingerprints are biometric data. They stay on this Mac in the Voices folder and are never uploaded.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Delete every person’s saved voices…", action: deleteAll)
                        .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(Palette.recording)
                }
                .font(.system(size: Rhythm.bodySize)).foregroundStyle(Palette.secondary)
                .frame(maxWidth: Rhythm.measure, alignment: .leading)
            }
        }
    }

    private func rows(_ list: [VoiceSample]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                let call = s.callID.flatMap { id in controller.meetings.first { $0.id == id } }
                GridRow {
                    Text((s.recorded ?? s.learned).formatted(.dateTime.month(.abbreviated).day().year()))
                        .foregroundStyle(Palette.secondary).monospacedDigit()
                    Group {
                        if let call {
                            Button(call.title) { controller.openMeeting(call.id) }.buttonStyle(.plain).foregroundStyle(Palette.ink).lineLimit(1)
                        } else {
                            Text(s.callID == nil ? "No call kept" : "A deleted meeting").foregroundStyle(Palette.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(s.origin.words).foregroundStyle(Palette.secondary).lineLimit(1).fixedSize()
                    Text([s.seconds.map { "\(Int($0.rounded())) s" }, VoiceSample.qualityWord(s.quality)].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(Palette.secondary).monospacedDigit()
                        .help("The length of speech in the sample, and how clear it is")
                }
                .padding(.vertical, 6)
                if i < list.count - 1 { GridRow { Hairline().gridCellColumns(4) } }
            }
        }
        .font(.system(size: Rhythm.bodySize))
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }
}
