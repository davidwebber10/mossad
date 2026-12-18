#if DEBUG
import Foundation
import MossadCore

/// `Mossad --read-trial "<person name or id>" [--profile <id>]`, `--read-trial --people "<a>,<b>"`, or
/// `--read-trial --all [--limit N]`, with `--model <id or alias>` for another model than the trial's own and
/// `--estimate-only` to send nothing. A debug build only. It writes the read of a person from the profile's own
/// calls with the profile's provider and key, and prints it with the dropped points and their reasons, to stdout.
/// With `--portrait "<person>"` (or `--portrait --people "<a>,<b>"`, `--portrait --all [--limit N]`) it sends the
/// portrait's request for the person's saved read, and with `--owner-portrait` the request for the owner's dials,
/// and prints the answer and what the checks keep of it (`PersonPortraitTrial`).
/// It saves nothing in the profile and takes no folder lock, so Mossad may stay open. It stops when a call records.
/// The key comes from the Keychain and is never printed.
enum ReadTrialCommand {
    static func run(_ args: [String]) -> Never {
        if Rehearsal.isOn { print("Mossad Rehearsal has no calls to read."); exit(1) }
        let defaults = UserDefaults.standard
        let typed = (defaults.string(forKey: "ownerName") ?? "").trimmingCharacters(in: .whitespaces)
        let owner = typed.isEmpty ? NSFullUserName() : typed
        let provider = AIProvider(rawValue: defaults.string(forKey: "aiProvider") ?? "") ?? .anthropic
        // The trial's own model is the People model of Settings > AI > Models, so it shows what the app would write.
        let chosen = PersonReadTrial.model(args, people: ModelJob.people.selection(provider: provider, choices: .read(defaults)))
        let server = LocalServer.url(from: defaults.string(forKey: "localServerURL") ?? "") ?? LocalServer.ollama
        let paths = Paths.live
        let home = FileManager.default.homeDirectoryForCurrentUser, environment = ProcessInfo.processInfo.environment
        // The token counts of the trial's own requests, outside the profile: the profile's usage log gets no row.
        let usage = FileManager.default.temporaryDirectory.appendingPathComponent("mossad-read-trial-\(UUID().uuidString)")
        Task {
            let status = await PersonReadTrial.command(args, paths: paths, owner: owner, plan: PersonReadWriter.plan(provider: provider, chosen: chosen), makeModel: { log in
                PersonReadWriter.model(provider: provider, chosen: chosen, key: provider.key.flatMap { Keychain.app.get($0) }, usage: log, serverURL: server)?.llm
            }, isLive: { PersonReadTrial.callIsLive(paths: paths, home: home, environment: environment) }, usageFolder: usage, say: { print($0); fflush(stdout) })
            exit(status)
        }
        dispatchMain()
    }
}
#endif
