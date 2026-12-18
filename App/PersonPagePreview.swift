import Foundation
import MossadCore

/// `MOSSAD_PERSON_PAGE=<json file>` in a preview: a made-up page (`PersonPageData.sampleFile`, such as the files in
/// `eval/person-page`) to show as the Overview of the person it names, so a picture of each state needs no
/// meetings, no reads, and no model. Its dates move to today. A click shows its effect and writes nothing.
@MainActor
enum PersonPagePreview {
    static func page(named name: String) -> PersonPageData? {
        guard DevHooks.preview, let path = ProcessInfo.processInfo.environment["MOSSAD_PERSON_PAGE"],
              let data = FileManager.default.contents(atPath: path), let page = PersonPageData.sample(data, now: Date()) else { return nil }
        return page.name == name ? page : nil
    }
}
