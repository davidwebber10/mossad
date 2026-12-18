import MossadCore
import SwiftUI

/// "Style": six pairs of opposites, each a track with the person's dot and the owner's ring. The side the person
/// leans to is in bold. A track with no dot is not known yet. A dot from the person's read opens the moment it
/// stands on; a counted dot opens the Knowledge tab at its trait; a dot with neither is no button.
struct PersonDialsView: View {
    let dials: [PersonaDial]
    let first: String
    let openKnowledge: (String?) -> Void
    let openMoment: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Rhythm.rowGap) {
            ForEach(dials) { dial in
                PersonDialRow(dial: dial, first: first, open: open(dial), opensMoment: dial.link != nil)
            }
            legend.padding(.top, Space.xs)
        }
        .frame(maxWidth: Rhythm.measure, alignment: .leading)
    }

    private func open(_ dial: PersonaDial) -> (() -> Void)? {
        if let link = dial.link { return { openMoment(link) } }
        return dial.traitID.map { id in { openKnowledge(id) } }
    }

    private var legend: some View {
        FlowLayout(spacing: Space.l) {
            HStack(spacing: Space.xs) {
                Circle().fill(Palette.accentFill).frame(width: PersonDialRow.legendMark, height: PersonDialRow.legendMark)
                Text(first)
            }
            if dials.contains(where: { $0.owner != nil }) {
                HStack(spacing: Space.xs) {
                    Circle().strokeBorder(PersonPageMark.you, lineWidth: PersonDialRow.ringLine)
                        .frame(width: PersonDialRow.legendMark, height: PersonDialRow.legendMark)
                    Text("You")
                }
            }
            if dials.contains(where: { $0.person == nil }) {
                Text("No dot: not known yet")
            }
        }
        .font(.system(size: Rhythm.secondarySize)).foregroundStyle(Palette.secondary)
        .accessibilityHidden(true)
    }
}

private struct PersonDialRow: View {
    let dial: PersonaDial
    let first: String
    /// Opens what the dot stands on; nil for a track with no dot and for a dot with nothing to open.
    let open: (() -> Void)?
    /// The dot opens a moment of a call, not a habit of the Knowledge tab.
    var opensMoment = false

    static let dot: CGFloat = 16
    static let ring: CGFloat = 14
    static let ringLine: CGFloat = 2
    /// The window's color around the dot, so it reads over the ring.
    static let halo: CGFloat = 3
    static let track: CGFloat = 6
    static let tick: CGFloat = 12
    static let legendMark: CGFloat = 11

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.l) {
                label(dial.left, side: .left).frame(width: Detail.labelColumn, alignment: .trailing).multilineTextAlignment(.trailing)
                track.frame(idealWidth: Detail.labelColumn, maxWidth: .infinity)
                label(dial.right, side: .right).frame(width: Detail.labelColumn, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    label(dial.left, side: .left)
                    Spacer(minLength: Space.s)
                    label(dial.right, side: .right)
                }
                track
            }
        }
        .help(optional: dial.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PersonPageWords.dial(dial, first: first))
        .accessibilityAddTraits(open == nil ? [] : .isButton)
        .accessibilityHint(open == nil ? "" : opensMoment ? "Opens the moment behind this" : "Opens Knowledge at this habit")
        .accessibilityAction { open?() }
    }

    private func label(_ text: String, side: PersonaDial.Side) -> some View {
        let leans = dial.leans == side
        return Text(text)
            .font(.system(size: Rhythm.bodySize, weight: leans ? .semibold : .regular))
            .foregroundStyle(leans ? Palette.ink : Palette.tertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var track: some View {
        GeometryReader { geo in
            let width = geo.size.width, middle = geo.size.height / 2
            // The marks stay whole at both ends.
            let x: (Double) -> CGFloat = { Self.dot / 2 + CGFloat(min(1, max(0, $0))) * max(0, width - Self.dot) }
            ZStack {
                Capsule().fill(Palette.fill).frame(height: Self.track).position(x: width / 2, y: middle)
                Rectangle().fill(Palette.bar).frame(width: 1, height: Self.tick).position(x: width / 2, y: middle)
                if let owner = dial.owner {
                    Circle().fill(Palette.window)
                        .overlay { Circle().strokeBorder(PersonPageMark.you, lineWidth: Self.ringLine) }
                        .frame(width: Self.ring, height: Self.ring)
                        .position(x: x(owner), y: middle)
                }
                if let person = dial.person {
                    Button { open?() } label: {
                        Circle().fill(Palette.accentFill)
                            .frame(width: Self.dot, height: Self.dot)
                            .padding(Self.halo)
                            .background(Palette.window, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(open == nil)
                    .help(optional: open == nil ? nil : opensMoment ? "Open the moment behind this" : "See the moments behind this")
                    .position(x: x(person), y: middle)
                }
            }
        }
        .frame(height: Self.dot + 2 * Self.halo)
    }
}
