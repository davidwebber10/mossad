import MossadCore
import SwiftUI

/// The Export group of a More menu: one item for each offer of the window's place. With `divided`, a divider
/// after it where it joins the page's own items.
struct ExportMenuItems: View {
    @EnvironmentObject var controller: AppController
    var divided = false

    var body: some View {
        let offers = controller.exportOffers
        if !offers.isEmpty {
            Section("Export") {
                ForEach(offers) { offer in
                    Button(offer.title) { controller.export(offer) }
                        .disabled(controller.exporting)
                }
            }
            if divided { Divider() }
        }
    }
}

/// The toolbar's own three-dot menu, for a page that has none: shown only when the page has something to export.
struct ToolbarExportMenu: View {
    @EnvironmentObject var controller: AppController

    var body: some View {
        if !controller.exportOffers.isEmpty {
            ToolbarCapsule {
                ToolbarMenuButton(icon: .more, label: "More", help: "Export this page") { ExportMenuItems() }
            }
        }
    }
}

/// The File menu's Export items: each offer by its command title, Shift-Command-E on the first PDF.
struct ExportCommands: View {
    @ObservedObject var controller: AppController

    var body: some View {
        let offers = controller.exportOffers
        if offers.isEmpty {
            Button("Export…") {}.disabled(true)
        } else {
            let firstPDF = offers.first { $0.kind.format == .pdf }?.id
            ForEach(offers) { offer in
                Button(offer.commandTitle) { controller.export(offer) }
                    .keyboardShortcut(offer.id == firstPDF ? KeyboardShortcut("e", modifiers: [.command, .shift]) : nil)
                    .disabled(controller.exporting)
            }
        }
    }
}
