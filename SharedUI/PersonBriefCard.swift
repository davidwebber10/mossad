import MossadCore
import SwiftUI

/// The coach's read on one person as prose, as the Mac's profile sets it: the headline in the lede step, where it
/// came from, then each of the coach's sections as a label over one paragraph. No card around it.
struct PersonBriefCard: View {
    let name: String
    let brief: PersonBrief?
    /// The one line in place of a read that is not there yet: how far the person is from the bar, in the bar's own
    /// words (`PersonReadBar.line`, the page's `readNeeds`). With none, nothing is said.
    var needs: String?
    var refreshing = false
    var refresh: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LabelColumn(label: "The coach’s read") {
                VStack(alignment: .leading, spacing: Rhythm.pairGap) {
                    if let brief {
                        Text(brief.headline)
                            .textRole(.lede).lineSpacing(Rhythm.secondaryLineGap)
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: Space.s) {
                            Text("From \(brief.calls) \(brief.calls == 1 ? "call" : "calls") · updated \(brief.updated.formatted(.relative(presentation: .named)))")
                            refreshButton
                        }
                        .textRole(.secondary).foregroundStyle(Palette.tertiary)
                    } else if let needs {
                        Text(needs)
                            .textRole(.body).foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let brief {
                ForEach(brief.sections, id: \.title) { section in
                    LabelColumn(label: section.title) { prose(section.points) }
                }
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var refreshButton: some View {
        if let refresh {
            if refreshing {
                Text("Reading…")
            } else {
                Button("Read again", action: refresh).buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
        }
    }

    /// The points as one paragraph; a point from a call ends in a quiet link that opens it.
    private func prose(_ points: [PersonBrief.Point]) -> some View {
        var text = AttributedString()
        for (i, point) in points.enumerated() {
            if i > 0 { text += AttributedString(" ") }
            text += AttributedString(point.text)
            if let id = point.callID, let url = URL(string: "mossad://call/\(id)") {
                var link = AttributedString(" ↗")
                link.link = url
                link.foregroundColor = Palette.tertiary
                text += link
            }
        }
        return Text(text)
            .textRole(.body).lineSpacing(Rhythm.secondaryLineGap)
            .foregroundStyle(Palette.ink)
            .tint(Palette.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
