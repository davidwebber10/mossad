import SwiftUI

/// A small (?) at the end of a row. Settings hold only settings: what a row has no room to say is behind this
/// button, in a small popover that reads top to bottom. VoiceOver reads the label, then the popover's text
/// (`spoken`), so the text needs no click.
struct HelpButton<Content: View>: View {
    let label: String
    let spoken: String
    @ViewBuilder var content: Content
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                // As tall as the control beside it, so the two sit on one line.
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(spoken)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            content
                .padding(Space.l)
                .frame(width: 300, alignment: .leading)
        }
    }
}
