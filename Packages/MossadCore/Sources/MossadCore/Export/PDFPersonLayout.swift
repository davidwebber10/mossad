import CoreGraphics
import Foundation

/// The blocks of a person's profile: the first-page hero, the week bars, the coach's read, the style dials, the
/// sentences about the two of you with the talk split, and the phrase chips.
extension PDFBlockLayout {
    // MARK: The hero

    mutating func hero(_ hero: ExportHero) {
        guard !hero.name.isEmpty else { return }
        let leads = slices.isEmpty && heroEyebrow != nil
        var head = heroHead(hero, eyebrow: leads ? heroEyebrow ?? "" : "")
        head.breakable = opens
        head.gap = gap(.rows)
        var new = [head]
        if var panel = heroPanel(hero) {
            panel.gap = PDFStyle.heroToPanel
            panel.breakable = false
            new.append(panel)
        }
        var figures = tileRows(hero.figures)
        for i in figures.indices {
            figures[i].gap = i > 0 ? PDFStyle.betweenFigures : (hero.hasPanel ? PDFStyle.heroToFigures : PDFStyle.headerToTiles)
            figures[i].breakable = false
        }
        new += figures
        append(new, gap: head.gap)
        last = .header
    }

    private func heroHead(_ hero: ExportHero, eyebrow: String) -> PDFSlice {
        let size = PDFStyle.heroMonogram
        let textX = left + (hero.monogram == nil ? 0 : size + PDFStyle.monogramGap)
        let textWidth = width - (textX - left)
        var marks: [PDFMark] = []
        var y: CGFloat = 0
        if !eyebrow.isEmpty {
            marks.append(mark(fonts.truncate(eyebrow, .eyebrow, width: textWidth), .eyebrow, x: textX, baseline: fonts.baseline(.eyebrow)))
            y += fonts.lineHeight(.eyebrow) + PDFStyle.eyebrowToTitle
        }
        // The name's line box holds space above its capitals: take it back so the eyebrow sits close.
        let nameTop = y - (fonts.baseline(.display) - fonts.metrics(.display).capHeight)
        let name = stack(hero.name, .display, x: textX, top: nameTop, width: textWidth)
        marks += name.marks
        y = nameTop + name.height
        for (i, line) in [hero.subtitle, hero.detail].compactMap({ $0 }).enumerated() {
            if i == 0 { y += PDFStyle.heroNameToSubtitle }
            let piece = stack(line, .subtitle, x: textX, top: y, width: textWidth)
            marks += piece.marks
            y += piece.height
        }
        var height = y
        if let monogram = hero.monogram {
            let shift = max((size - height) / 2, 0)
            if shift > 0 { marks = marks.map { $0.moved(by: 0, shift) } }
            let top = max((height - size) / 2, 0)
            height = max(height, size)
            let initials = fonts.shown(monogram, .monogram)
            let baseline = top + size / 2 + fonts.metrics(.monogram).capHeight / 2
            marks.insert(mark(initials, .monogram, x: left + (size - fonts.width(initials, .monogram)) / 2, baseline: baseline), at: 0)
            marks.insert(.circle(CGRect(x: left, y: top, width: size, height: size), PDFStyle.accentTint), at: 0)
        }
        return PDFSlice(height: height, marks: marks, kind: .header)
    }

    /// The tinted panel: the archetype with its line, then the two sentences side by side where the width allows.
    private func heroPanel(_ hero: ExportHero) -> PDFSlice? {
        guard let archetype = hero.archetype else { return nil }
        let pad = PDFStyle.panelPadding
        let x = left + pad
        let inner = width - pad * 2
        var marks: [PDFMark] = []
        var y = pad
        marks.append(.rect(CGRect(origin: CGPoint(x: x, y: y), size: PDFStyle.panelKicker), PDFStyle.accent, radius: 0))
        y += PDFStyle.panelKicker.height + PDFStyle.panelKickerToLabel
        if let label = hero.label {
            marks.append(mark(fonts.truncate(label, .eyebrow, width: inner), .eyebrow, x: x, baseline: y + fonts.baseline(.eyebrow)))
            y += fonts.lineHeight(.eyebrow) + PDFStyle.panelLabelToName
        }
        let nameTop = y - (fonts.baseline(.archetype) - fonts.metrics(.archetype).capHeight)
        let name = stack(archetype, .archetype, x: x, top: nameTop, width: inner)
        marks += name.marks
        y = nameTop + name.height
        if let line = hero.line {
            y += PDFStyle.panelNameToLine
            let piece = stack(line, .lead, x: x, top: y, width: min(inner, PDFStyle.panelLineMax))
            marks += piece.marks
            y += piece.height
        }
        let powers = hero.powers
        if !powers.isEmpty {
            y += PDFStyle.panelToRule
            marks.append(.rect(CGRect(x: x, y: y, width: inner, height: PDFStyle.rule), PDFStyle.panelRule, radius: 0))
            y += PDFStyle.rule + PDFStyle.panelRuleToPowers
            let beside = powers.count > 1 && inner >= PDFStyle.panelSplitMin
            let column = beside ? (inner - PDFStyle.panelColumnGap) / 2 : min(inner, PDFStyle.panelLineMax)
            var tallest: CGFloat = 0
            for (i, power) in powers.enumerated() {
                let px = beside ? x + CGFloat(i) * (column + PDFStyle.panelColumnGap) : x
                if !beside, i > 0 { y += PDFStyle.betweenBlocks }
                marks.append(mark(fonts.truncate(power.label, .figureLabel, width: column), .figureLabel, x: px,
                                  baseline: y + fonts.baseline(.figureLabel)))
                let textTop = y + fonts.lineHeight(.figureLabel) + PDFStyle.panelPowerLabelToText
                let piece = stack(power.value, .body, x: px, top: textTop, width: column)
                marks += piece.marks
                let height = textTop + piece.height - y
                if beside { tallest = max(tallest, height) } else { y += height }
            }
            y += tallest
        }
        // The last line's box holds room under its baseline: the pad looks even without all of it.
        let height = y + pad - 3
        marks.insert(.rect(CGRect(x: left, y: 0, width: width, height: height), PDFStyle.accentTint, radius: PDFStyle.panelRadius), at: 0)
        return PDFSlice(height: height, marks: marks)
    }

    // MARK: Weeks

    mutating func weeks(_ weeks: ExportWeeks) {
        guard !weeks.counts.isEmpty else { return }
        var marks: [PDFMark] = []
        var y: CGFloat = 0
        if let state = weeks.state {
            marks += stateCapsule(state, weeks.stateTone)
            y += PDFStyle.chipHeight + PDFStyle.weeksStateToPlot
        }

        let count = weeks.counts.count
        let between = min(PDFStyle.weeksBarGap, width / CGFloat(count * 3))
        let bar = min((width - between * CGFloat(count - 1)) / CGFloat(count), PDFStyle.weeksBarMax)
        // The scale never ends under two meetings: a week with one is then half of the height, not all of it.
        let highest = weeks.counts.max() ?? 0
        let most = max(highest, 2)
        // The plot is as high as its highest bar, so low bars leave no empty band over them.
        let foot = y + max(PDFStyle.weeksPlot * CGFloat(highest) / CGFloat(most), PDFStyle.weeksEmpty * 2)
        func x(_ index: Int) -> CGFloat { left + CGFloat(index) * (bar + between) }
        for (i, meetings) in weeks.counts.enumerated() {
            // A week with no meeting keeps its place as a thin mark on the baseline.
            let height = meetings > 0 ? max(PDFStyle.weeksPlot * CGFloat(meetings) / CGFloat(most), PDFStyle.weeksEmpty * 2) : PDFStyle.weeksEmpty
            marks.append(.rect(CGRect(x: x(i), y: foot - height, width: bar, height: height),
                               meetings > 0 ? PDFStyle.weekBar : PDFStyle.weekEmpty, radius: meetings > 0 ? PDFStyle.weeksBarRadius : 0))
        }
        y = foot
        if !weeks.labels.isEmpty {
            let baseline = y + PDFStyle.weeksPlotToAxis + fonts.baseline(.axis)
            var free = left
            for label in weeks.labels where x(label.index) >= free {
                marks.append(mark(label.text, .axis, x: x(label.index), baseline: baseline))
                free = x(label.index) + fonts.width(label.text, .axis) + PDFStyle.chipGap
            }
            y += PDFStyle.weeksPlotToAxis + fonts.lineHeight(.axis)
        }
        var new = [PDFSlice(height: y, marks: marks)]
        if let facts = weekFacts(weeks.facts) { new.append(facts) }
        new[0].breakable = opens
        for i in new.indices.dropFirst() { new[i].breakable = false }
        append(new, gap: gap(.rows))
        last = .other
    }

    private func stateCapsule(_ state: String, _ tone: ExportWeeks.Tone) -> [PDFMark] {
        let color: PDFColor = switch tone {
        case .good: PDFStyle.done
        case .attention: PDFStyle.accent
        case .plain: PDFStyle.secondary
        }
        let height = PDFStyle.chipHeight
        let pad = PDFStyle.chipPadding
        let dot = PDFStyle.weeksToneDot
        let text = fonts.truncate(state, .state, width: width - pad * 2 - dot - PDFStyle.legendMarkGap - 2)
        let m = fonts.metrics(.state)
        let baseline = (height - (m.ascent + m.descent)) / 2 + m.ascent
        let capsule = pad + dot + PDFStyle.legendMarkGap + 1 + fonts.width(text, .state) + pad + 2
        return [.rect(CGRect(x: left, y: 0, width: capsule, height: height), color.opacity(0.1), radius: height / 2),
                .circle(CGRect(x: left + pad, y: (height - dot) / 2, width: dot, height: dot), color),
                mark(text, .state, x: left + pad + dot + PDFStyle.legendMarkGap + 1, baseline: baseline, color: color)]
    }

    /// Up to three facts in thirds of the column, each under its own hairline.
    private func weekFacts(_ facts: [ExportFact]) -> PDFSlice? {
        guard !facts.isEmpty else { return nil }
        let value = PDFRole.figureValue(PDFStyle.figureSmallest)
        let gap = PDFStyle.weeksFactGap
        let column = (width - gap * 2) / 3
        var marks: [PDFMark] = []
        var tallest: CGFloat = 0
        for (i, fact) in facts.enumerated() {
            let x = left + CGFloat(i) * (column + gap)
            marks.append(.rect(CGRect(x: x, y: 0, width: column, height: PDFStyle.rule), PDFStyle.hairline, radius: 0))
            let top = stack(fact.value, value, x: x, top: PDFStyle.rule + PDFStyle.weeksFactRuleToValue, width: column)
            let under = stack(fact.label, .secondary, x: x, top: PDFStyle.rule + PDFStyle.weeksFactRuleToValue + top.height + PDFStyle.detailGap,
                              width: column)
            marks += top.marks + under.marks
            tallest = max(tallest, PDFStyle.rule + PDFStyle.weeksFactRuleToValue + top.height + PDFStyle.detailGap + under.height)
        }
        var slice = PDFSlice(height: tallest, marks: marks)
        slice.gap = PDFStyle.weeksAxisToFacts
        return slice
    }

    // MARK: The read

    /// The headline at full width, then each section with its title in the label column and its points beside it.
    mutating func read(_ read: ExportRead) {
        guard !read.isEmpty else { return }
        let opening = opens
        var new: [PDFSlice] = []
        if let headline = read.headline { new += lines(headline, .lead, x: left, width: width) }
        for i in new.indices { new[i].breakable = false }
        let labelWidth = min(width * PDFStyle.factLabelShare, PDFStyle.factLabelMax)
        let textX = left + labelWidth + PDFStyle.columnGap
        let textWidth = width - labelWidth - PDFStyle.columnGap
        // The title's first baseline sits on its first point's.
        let shift = fonts.baseline(.body) - fonts.baseline(.subsection)
        for (s, section) in read.sections.enumerated() {
            for (p, point) in section.points.enumerated() {
                var rows = readPoint(point, x: textX, width: textWidth)
                if p == 0 {
                    let title = stack(section.title, .subsection, x: left, top: shift, width: labelWidth)
                    rows[0].marks.insert(contentsOf: title.marks, at: 0)
                    rows[0].kind = .label
                }
                // A page may end between two points and between two sections; the first point stays with the headline.
                rows[0].breakable = !new.isEmpty && (s > 0 || p > 0)
                if !new.isEmpty {
                    rows[0].gap = p > 0 ? PDFStyle.betweenReadPoints : (s > 0 ? PDFStyle.betweenReadSections : PDFStyle.readHeadlineToSections)
                }
                new += rows
            }
        }
        new[0].breakable = opening
        append(new, gap: gap(.rows))
        last = .other
    }

    /// The words to say stand in quote marks, as the page shows them: the read holds the words alone. Words that come
    /// with their own marks keep them.
    static func quoted(_ words: String) -> String {
        guard let first = words.first, !"\"'\u{201C}\u{2018}".contains(first) else { return words }
        return "\u{201C}\(words)\u{201D}"
    }

    /// One point in one piece: its text, what to try, and its proof lines beside a thin rule.
    private func readPoint(_ point: ExportRead.Point, x: CGFloat, width: CGFloat) -> [PDFSlice] {
        var rows = lines(point.text, .body, x: x, width: width)
        if let say = point.say {
            let word = ExportRead.tryWord
            let indent = fonts.width(word, .bodyStrong) + PDFStyle.readTryGap
            var more = lines(Self.quoted(say), .body, x: x + indent, width: width - indent)
            more[0].marks.insert(mark(word, .bodyStrong, x: x, baseline: fonts.baseline(.bodyStrong), color: PDFStyle.accent), at: 0)
            more[0].gap = PDFStyle.readTextToTry
            rows += more
        }
        var first = true
        for proof in point.proofs {
            var more = lines(proof, .secondary, x: x + PDFStyle.readProofIndent, width: width - PDFStyle.readProofIndent)
            if first {
                more[0].gap = PDFStyle.readTextToProofs
            } else {
                // The gap between two proofs is inside the slice, so the rule beside them runs unbroken.
                more[0].height += PDFStyle.detailGap * 2
                more[0].marks = more[0].marks.map { $0.moved(by: 0, PDFStyle.detailGap * 2) }
            }
            for i in more.indices {
                more[i].marks.insert(.rect(CGRect(x: x, y: 0, width: PDFStyle.readProofRule, height: more[i].height), PDFStyle.hairline.opacity(0.2),
                                           radius: 0), at: 0)
            }
            rows += more
            first = false
        }
        for i in rows.indices { rows[i].breakable = false }
        return rows
    }

    // MARK: Dials

    mutating func dials(_ dials: [ExportDial], name: String) {
        guard !dials.isEmpty else { return }
        // Both word columns are as wide, so the tracks stand in the middle of the page.
        let widest = dials.flatMap { [$0.left, $0.right] }.map { fonts.width($0, .bodyStrong) }.max() ?? 0
        let column = min(widest, width * PDFStyle.dialWordShare)
        let trackX = left + column + PDFStyle.dialWordGap
        let track = width - (column + PDFStyle.dialWordGap) * 2
        let height = fonts.lineHeight(.body)
        let baseline = fonts.baseline(.body)
        let middle = height / 2
        var new: [PDFSlice] = []
        for (i, dial) in dials.enumerated() {
            let known = dial.value != nil
            func word(_ text: String, strong: Bool, quiet: Bool) -> (text: String, role: PDFRole, color: PDFColor) {
                let role: PDFRole = strong ? .bodyStrong : .body
                return (fonts.truncate(text, role, width: column), role, quiet ? PDFStyle.secondary : PDFStyle.ink)
            }
            let leansLeft = known && dial.leans == .left, leansRight = known && dial.leans == .right
            let l = word(dial.left, strong: leansLeft, quiet: !known || leansRight)
            let r = word(dial.right, strong: leansRight, quiet: !known || leansLeft)
            var marks: [PDFMark] = [mark(l.text, l.role, x: left + column - fonts.width(l.text, l.role), baseline: baseline, color: l.color)]
            marks.append(.rect(CGRect(x: trackX, y: middle - PDFStyle.dialTrack / 2, width: track, height: PDFStyle.dialTrack),
                               PDFStyle.dialTrackColor, radius: PDFStyle.dialTrack / 2))
            let tick = PDFStyle.dialTick
            marks.append(.rect(CGRect(x: trackX + track / 2 - tick.width / 2, y: middle - tick.height / 2, width: tick.width, height: tick.height),
                               PDFStyle.dialTickColor, radius: 0))
            // The ring first: where both stand on one place, the dot shows inside it.
            if let owner = dial.owner { marks.append(dialRing(at: trackX + track * owner, middle)) }
            if let value = dial.value { marks.append(dialDot(at: trackX + track * value, middle)) }
            marks.append(mark(r.text, r.role, x: trackX + track + PDFStyle.dialWordGap, baseline: baseline, color: r.color))
            var slice = PDFSlice(height: height, marks: marks)
            slice.gap = i > 0 ? PDFStyle.betweenDials : 0
            slice.breakable = keepsRows(i, of: dials.count)
            new.append(slice)
        }
        if var legend = dialLegend(dials, name: name, x: trackX) {
            legend.gap = PDFStyle.dialsToLegend
            legend.breakable = false
            new.append(legend)
        }
        new[0].breakable = opens
        append(new, gap: gap(.rows))
        last = .other
    }

    private func dialDot(at x: CGFloat, _ y: CGFloat) -> PDFMark {
        let size = PDFStyle.dialDot
        return .circle(CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size), PDFStyle.accent)
    }

    private func dialRing(at x: CGFloat, _ y: CGFloat) -> PDFMark {
        let size = PDFStyle.dialRing
        return .ring(CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size), PDFStyle.dialRingColor, width: PDFStyle.dialRingLine)
    }

    /// "Sam" after a dot and "You" after a ring when the owner has a mark, then what no dot means.
    private func dialLegend(_ dials: [ExportDial], name: String, x: CGFloat) -> PDFSlice? {
        let words = ExportDial.legend(dials, name: name)
        guard !words.isEmpty else { return nil }
        let height = fonts.lineHeight(.note)
        let baseline = fonts.baseline(.note)
        var marks: [PDFMark] = []
        var at = x
        let owners = dials.contains { $0.owner != nil }
        for word in words {
            let isOwner = owners && word == ExportDial.ownerWord
            let isPerson = owners && !isOwner && word != ExportDial.unknownNote
            if isPerson || isOwner {
                // The legend's marks at the size of the note's capitals.
                let size = isOwner ? PDFStyle.dialRing * 0.7 : PDFStyle.dialDot * 0.7
                let box = CGRect(x: at, y: height / 2 - size / 2, width: size, height: size)
                marks.append(isOwner ? .ring(box, PDFStyle.dialRingColor, width: 1) : .circle(box, PDFStyle.accent))
                at += size + PDFStyle.legendMarkGap
            }
            marks.append(mark(word, .note, x: at, baseline: baseline))
            at += fonts.width(word, .note) + PDFStyle.legendItemGap
        }
        return PDFSlice(height: height, marks: marks)
    }

    // MARK: You and them

    mutating func pairs(_ pairs: [ExportPair]) {
        let shown = pairs.filter { !$0.text.isEmpty }
        guard !shown.isEmpty else { return }
        let size = PDFStyle.pairMark
        let textX = left + size + PDFStyle.pairMarkGap
        let textWidth = width - size - PDFStyle.pairMarkGap
        let new = shown.map { pair -> PDFSlice in
            let text = stack(pair.text, .body, x: textX, top: 0, width: textWidth)
            var marks = pairMark(differs: pair.differs, top: (fonts.lineHeight(.body) - size) / 2) + text.marks
            var height = text.height
            if let tip = pair.tip {
                let under = stack(tip, .secondary, x: textX, top: height + PDFStyle.detailGap, width: textWidth)
                marks += under.marks
                height += PDFStyle.detailGap + under.height
            }
            return PDFSlice(height: height, marks: marks)
        }
        rows(new, between: PDFStyle.betweenPairs)
    }

    /// A small square with "is not" or "is": drawn, not typed, so a copy of the page's text holds no stray sign.
    private func pairMark(differs: Bool, top: CGFloat) -> [PDFMark] {
        let size = PDFStyle.pairMark
        let color = differs ? PDFStyle.accent : PDFStyle.secondary
        let box = CGRect(x: left, y: top, width: size, height: size)
        let inset = size * 0.3, lift = size * 0.11
        func bar(_ y: CGFloat) -> PDFMark { .path([CGPoint(x: box.minX + inset, y: y), CGPoint(x: box.maxX - inset, y: y)], color, width: 1.2) }
        var marks: [PDFMark] = [.rect(box, differs ? PDFStyle.accentTint.opacity(0.14) : PDFStyle.fill, radius: 4),
                                bar(box.midY - lift), bar(box.midY + lift)]
        if differs {
            marks.append(.path([CGPoint(x: box.midX + size * 0.1, y: box.minY + size * 0.26), CGPoint(x: box.midX - size * 0.1, y: box.maxY - size * 0.26)],
                               color, width: 1.2))
        }
        return marks
    }

    /// One bar in two tones: the first share from the left, the second from the right, and what is left between them.
    mutating func split(_ split: ExportSplit) {
        guard !split.isEmpty else { return }
        var marks: [PDFMark] = []
        let baseline = fonts.baseline(.bodyStrong)
        let half = (width - PDFStyle.columnGap) / 2
        let l = fonts.truncate(split.leftLabel, .bodyStrong, width: half), r = fonts.truncate(split.rightLabel, .bodyStrong, width: half)
        if !l.isEmpty { marks.append(mark(l, .bodyStrong, x: left, baseline: baseline, color: PDFStyle.secondary)) }
        if !r.isEmpty { marks.append(mark(r, .bodyStrong, x: left + width - fonts.width(r, .bodyStrong), baseline: baseline, color: PDFStyle.accent)) }
        var y = l.isEmpty && r.isEmpty ? 0 : fonts.lineHeight(.bodyStrong) + PDFStyle.splitLabelToBar
        let bar = PDFStyle.splitBar
        marks.append(.rect(CGRect(x: left, y: y, width: width, height: bar), PDFStyle.fill, radius: bar / 2))
        // One bar read from the left: the owner's share, the person's right after it, and what is left of the whole.
        let first = width * split.left, second = width * split.right
        if second > 0 {
            marks.append(.rect(CGRect(x: left, y: y, width: max(first + second, bar), height: bar), PDFStyle.accent, radius: bar / 2))
        }
        if first > 0 {
            marks.append(.rect(CGRect(x: left, y: y, width: max(first, second > 0 ? 0 : bar), height: bar), PDFStyle.splitOwner,
                               radius: bar / 2))
        }
        if first > 0, second > 0 {
            // The owner's end is square where the two tones meet, and a seam of paper keeps them apart.
            let square = min(bar / 2, first)
            marks.append(.rect(CGRect(x: left + first - square, y: y, width: square, height: bar), PDFStyle.splitOwner, radius: 0))
            marks.append(.rect(CGRect(x: left + first, y: y, width: PDFStyle.splitSeam, height: bar), PDFStyle.paper, radius: 0))
        }
        y += bar
        if let caption = split.caption {
            let piece = stack(caption, .note, x: left, top: y + PDFStyle.splitBarToCaption, width: width)
            marks += piece.marks
            y += PDFStyle.splitBarToCaption + piece.height
        }
        rows([PDFSlice(height: y, marks: marks)])
    }

    // MARK: Phrases

    mutating func phrases(_ phrases: [ExportPhrase]) {
        let shown = phrases.filter { !$0.text.isEmpty }
        guard !shown.isEmpty else { return }
        struct Chip { var marks: [PDFMark]; var size: CGSize }
        let padX = PDFStyle.phrasePaddingX, padY = PDFStyle.phrasePaddingY
        let chips = shown.map { phrase -> Chip in
            let role = PDFRole.phrase(phrase.weight)
            let count = phrase.countText
            let countWidth = fonts.width(count, .phraseCount)
            let close = "\u{201D}"
            let room = width - padX * 2 - PDFStyle.phraseCountGap - countWidth
            // A phrase longer than the column is cut inside its quotes.
            var text = phrase.quoted
            if fonts.width(text, role) > room {
                text = fonts.truncate(String(text.dropLast()), role, width: room - fonts.width(close, role)) + close
            }
            let textWidth = fonts.width(text, role)
            let size = CGSize(width: padX * 2 + textWidth + PDFStyle.phraseCountGap + countWidth, height: fonts.lineHeight(role) + padY * 2)
            let baseline = padY + fonts.baseline(role)
            return Chip(marks: [.rect(CGRect(origin: .zero, size: size), PDFStyle.accentTint, radius: size.height / 2),
                                mark(text, role, x: padX, baseline: baseline),
                                mark(count, .phraseCount, x: padX + textWidth + PDFStyle.phraseCountGap, baseline: baseline)],
                        size: size)
        }
        var new: [PDFSlice] = []
        var row: [Chip] = []
        var used: CGFloat = 0
        func close() {
            guard !row.isEmpty else { return }
            let height = row.map(\.size.height).max() ?? 0
            var slice = PDFSlice(height: height)
            var x = left
            for chip in row {
                slice.marks += chip.marks.map { $0.moved(by: x, (height - chip.size.height) / 2) }
                x += chip.size.width + PDFStyle.phraseGap
            }
            new.append(slice)
        }
        for chip in chips {
            if !row.isEmpty, used + chip.size.width > width {
                close()
                row = []
                used = 0
            }
            row.append(chip)
            used += chip.size.width + PDFStyle.phraseGap
        }
        close()
        rows(new, between: PDFStyle.phraseGap)
    }
}
