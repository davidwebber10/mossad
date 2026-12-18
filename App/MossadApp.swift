import AppKit
import SwiftUI
import MossadCore

@main
struct MossadEntry {
    static func main() {
        // First of all, before anything reads a setting, the Keychain, or `Paths.live`: which profile this process
        // is (the registry is read here and nowhere earlier). A preview runs only on a made-up folder and an unknown
        // profile does not start. Then a preview or a profile reads and writes its own settings; the Mac-wide keys
        // stay in the real domain (`MacDefaults`).
        let identity = AppIdentity.current
        if let refusal = identity.refusal(home: FileManager.default.homeDirectoryForCurrentUser, environment: ProcessInfo.processInfo.environment) {
            FileHandle.standardError.write(Data((refusal + "\n").utf8))
            exit(2)
        }
        if !identity.isolateDefaults() {
            let whose = identity.isPreview ? "the preview" : "the profile"
            FileHandle.standardError.write(Data("Mossad: \(whose) could not use its own settings; not starting.\n".utf8))
            exit(2)
        }
        // Before the first request. Only the window app removes what an older build kept; a preview has the app's
        // bundle id and leaves the app's files alone.
        let isWindowApp = !identity.isPreview && !WorkerLaunch.isWorker(CommandLine.arguments)
            && !CommandLine.arguments.contains(where: AppIdentity.commands.contains)
        WebCache.turnOff(removing: isWindowApp ? WebCache.folder : nil)
        // An instance started by a switch waits, 10 s in all, for the old one to let go of the Mac-wide lock and then
        // of this profile's folder, so its hot keys and its folder are free. Before the app object exists.
        let wait = ProfileSwitch.waitSeconds(CommandLine.arguments)
        if wait > 0, !CommandLine.arguments.contains(where: AppIdentity.commands.contains) {
            let start = Date()
            _ = InstanceLock.waitUntilFree(root: identity.macWideLockFolder(home: FileManager.default.homeDirectoryForCurrentUser,
                                                                            environment: ProcessInfo.processInfo.environment), timeout: wait)
            _ = InstanceLock.waitUntilFree(root: Paths.live.root, timeout: max(0, wait - Date().timeIntervalSince(start)))
        }
        // Before any resolver: the app, `--mcp`, and each command-line step read the same company domains.
        CompanyDomains.loadSaved()
        // The build flag says what this copy does; the bundle id picks its folder and Keychain. They must agree.
        if let mismatch = AppIdentity.current.mismatch(rehearsalBuild: Rehearsal.isOn) { preconditionFailure(mismatch) }
        // `--profile <id> --worker`: a profile's background run, with no window. Handed over before anything else.
        if WorkerLaunch.isWorker(CommandLine.arguments) { WorkerEntry.run(identity) }
        // `--import-keys` copies API keys from the environment (Doppler) into the Keychain and exits.
        if CommandLine.arguments.contains("--import-keys") {
            let stored = importKeys(from: ProcessInfo.processInfo.environment, into: .app)
            print(stored.isEmpty ? "No keys found in the environment." : "Stored: " + stored.map(\.rawValue).joined(separator: ", "))
            exit(stored.isEmpty ? 1 : 0)
        }
        // `--mcp` serves the meetings to other AI apps over stdio, with no UI and no recording. Its one write is
        // `add_next_time_point`, to the owner's own list.
        if CommandLine.arguments.contains("--mcp") {
            // Rehearsal never serves the meetings.
            if Rehearsal.isOn { print("Mossad Rehearsal does not serve MCP."); exit(1) }
            // For the usage statistics' "mcp" feature: only the date of the last start.
            UserDefaults.standard.set(Date(), forKey: AppController.mcpLastUsedKey)
            let owner = UserDefaults.standard.string(forKey: "ownerName") ?? NSFullUserName()
            // The coach's reads of how people think: on for other AI apps, unless the owner turned it off. Read at each
            // call, so a switch turned off reaches this process, which an AI app keeps for days.
            // `--mcp --profile <id>` serves that profile under its own name; `--mcp` alone is the first profile, `mossad`.
            let name = MCPCommand(profile: identity.profile, among: identity.registry.registry.live).serverName
            // A profile deleted while an AI app keeps this process: each tool call reads the registry once and ends.
            let check: @Sendable () -> Bool = {
                let env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser
                let madeUp = env["MOSSAD_PROFILES"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
                let read = madeUp.map { ProfileRegistry.load(from: $0) } ?? ProfileRegistry.load(from: ProfileRegistry.fileURL(home: home), home: home)
                return ProfileLaunch.stillServes(identity.profile.id, registry: read)
            }
            let stillServes: (@Sendable () -> Bool)? = identity.profile.isDefault ? nil : check
            MCPServer(paths: .live, owner: owner, name: name, stillServes: stillServes, settings: { ToolSettings.read(.standard) }).run()
            exit(0)
        }
        // `--persona-eval --gold <folder> [--cap 15] [--model claude-sonnet-5-5] [--out <folder>] [--estimate-only]` runs the
        // persona eval on the made-up gold set. It prints its estimated cost first and stops at the cap ($15 at most).
        // It reads no meeting and writes nothing in the data folder; the key comes from the Keychain and is never printed.
        if CommandLine.arguments.contains("--persona-eval") {
            if Rehearsal.isOn { print("Mossad Rehearsal does not run the eval."); exit(1) }
            let args = CommandLine.arguments
            Task {
                let status = await PersonaEval.command(args, key: { Keychain.app.get(.anthropic) }, say: { print($0); fflush(stdout) })
                exit(status)
            }
            dispatchMain()
        }
        // `--persona-fill [--go] [--cap 1]` reads the stored calls once for the coach's reads of how people think. It
        // prints the estimated cost; only `--go` sends requests, and only while the app is not open.
        if CommandLine.arguments.contains("--persona-fill") {
            if Rehearsal.isOn { print("Mossad Rehearsal has no calls to read."); exit(1) }
            let args = CommandLine.arguments
            // Only the app that holds this profile's folder is in the way; another profile's app may stay open.
            // One look, as on main: the lock is let go at once, so an app that starts during the fill still records.
            if args.contains("--go"), case .taken = InstanceLock.acquire(root: Paths.live.root) {
                print(PersonaFill.openMessage(identity.profile))
                exit(1)
            }
            let defaults = UserDefaults.standard
            let typed = (defaults.string(forKey: "ownerName") ?? "").trimmingCharacters(in: .whitespaces)
            let owner = typed.isEmpty ? NSFullUserName() : typed
            // The models of Settings > AI > Models: the habit pass on its small step's model, the archetypes on the People model.
            let settings = ServiceSettings.read(defaults, fullUserName: NSFullUserName())
            let key: (APIKey) -> String? = { Keychain.app.get($0) }
            Task {
                let status = await PersonaFill.command(args, paths: .live, owner: owner, plan: settings.plan(for: .habits), makeModel: { usage in
                    settings.languageModel(for: .habits, key: key, usage: usage)
                }, archetype: settings.plan(for: .people).map { plan in (plan, { settings.languageModel(for: .people, key: key, usage: $0) }) },
                say: { print($0); fflush(stdout) })
                exit(status)
            }
            dispatchMain()
        }
        // `--read-trial "<person>" | --people "<a>,<b>" | --all [--limit N]`, with `--model <id or alias>`, in a debug build only: the trial of
        // a person's read. It only reads.
        #if DEBUG
        if CommandLine.arguments.contains("--read-trial") { ReadTrialCommand.run(CommandLine.arguments) }
        #endif
        // `--people-migration dry-run | apply | revert | apply-references | revert-references [--out <folder>]` shows or makes the move to person ids and
        // exits. A dry run with `--out` writes nothing in the data folder.
        if CommandLine.arguments.contains("--people-migration") {
            if Rehearsal.isOn { print("Mossad Rehearsal has no people to migrate."); exit(1) }
            // The rule of the app: an empty name is the account's full name, so the dry run shows what the app does.
            let typed = (UserDefaults.standard.string(forKey: "ownerName") ?? "").trimmingCharacters(in: .whitespaces)
            let owner = typed.isEmpty ? NSFullUserName() : typed
            let notDuplicates = (UserDefaults.standard.string(forKey: "peopleNotDuplicates") ?? "").split(separator: "\n").map(String.init)
            let result = PeopleMigration.command(CommandLine.arguments, paths: .live, ownerName: owner, notDuplicates: notDuplicates)
            print(result.text)
            exit(result.status)
        }
        // `--cut <call id> --at <seconds>[,<seconds>…] [--dry-run]` cuts one recording into meetings (`Pipeline.cut`), for
        // support and the repair of a recording that held two calls. Refused while Mossad is open; no menu item.
        if CommandLine.arguments.contains("--cut") {
            if Rehearsal.isOn { print("Mossad Rehearsal has no recordings to cut."); exit(1) }
            let typed = (UserDefaults.standard.string(forKey: "ownerName") ?? "").trimmingCharacters(in: .whitespaces)
            let owner = typed.isEmpty ? NSFullUserName() : typed
            let args = CommandLine.arguments
            Task {
                let result = await CutCommand.run(args, paths: .live, ownerName: owner)
                print(result.text)
                fflush(stdout)
                exit(result.status)
            }
            dispatchMain()
        }
        MossadApp.main()
    }
}

struct MossadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var controller = AppController()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: controller, permissions: controller.permissions)
        } label: {
            MenuBarIcon(controller: controller)
        }
        .menuBarExtraStyle(.window)
        .commands { MossadCommands(controller: controller) }

    }
}

/// The five waveform bars: a template image when idle, red bars and the elapsed time while recording.
/// The menu bar draws one image only: a TimelineView or a mixed view there makes the item disappear.
struct MenuBarIcon: View {
    @ObservedObject var controller: AppController

    var body: some View {
        if case .recording(_, let since) = controller.status {
            RecordingMenuBarIcon(since: since)
        } else if Rehearsal.isOn {
            Image(nsImage: Self.rehearsal)
        } else if let menu = controller.profileMenu {
            // With two profiles or more, the bars carry the active profile's color as a small mark.
            Image(nsImage: Self.marked(on: controller.isOn, color: menu.color.nsColor, name: menu.title))
        } else {
            Image(nsImage: controller.isOn ? Self.idle : Self.off)
        }
    }

    /// Dimmed bars while Mossad is turned off.
    static let off: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            drawBars(.black.withAlphaComponent(0.35), in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mossad is off"
        return image
    }()

    /// Bar x positions and spans on an 18 pt grid, from the design.
    private static let bars: [(x: CGFloat, top: CGFloat, bottom: CGFloat)] = [
        (2.5, 7, 11), (5.75, 4.5, 13.5), (9, 2.5, 15.5), (12.25, 5.5, 12.5), (15.5, 7.5, 10.5),
    ]

    fileprivate static func drawBars(_ color: NSColor, in rect: NSRect) {
        color.setStroke()
        for bar in bars {
            let path = NSBezierPath()
            path.lineWidth = 2.2
            path.lineCapStyle = .round
            // AppKit's y axis points up; the design's spans are measured from the top.
            path.move(to: NSPoint(x: bar.x, y: rect.height - bar.top))
            path.line(to: NSPoint(x: bar.x, y: rect.height - bar.bottom))
            path.stroke()
        }
    }

    static let idle: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            drawBars(.black, in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mossad"
        return image
    }()

    /// The bars with a small "Rehearsal" after them, so the copy for trying setup never passes for the real app.
    static let rehearsal: NSImage = {
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let text = NSAttributedString(string: "Rehearsal", attributes: [.font: font, .foregroundColor: NSColor.black])
        let size = NSSize(width: ceil(18 + 4 + text.size().width), height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            drawBars(.black, in: NSRect(x: 0, y: 0, width: 18, height: 18))
            text.draw(at: NSPoint(x: 22, y: (rect.height - text.size().height) / 2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mossad Rehearsal"
        return image
    }()

    /// The bars with a 5 pt dot of the profile's color at the bottom trailing corner. Drawn when the menu bar
    /// draws it, so the bars follow its light or dark look.
    static func marked(on: Bool, color: NSColor, name: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            drawBars(NSColor.labelColor.withAlphaComponent(on ? 1 : 0.35), in: rect)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width - 5, y: 0, width: 5, height: 5)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = on ? "Mossad, profile \(name)" : "Mossad is off, profile \(name)"
        return image
    }

    /// Drawn when the menu bar draws it, so the time follows its light or dark look.
    static func recording(_ time: String) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let text = NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let size = NSSize(width: ceil(18 + 5 + text.size().width), height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            drawBars(.systemRed, in: NSRect(x: 0, y: 0, width: 18, height: 18))
            text.draw(at: NSPoint(x: 23, y: (rect.height - text.size().height) / 2))
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Recording \(time)"
        return image
    }
}

/// The recording icon with its clock. A separate view, so the 1 s timer only exists while recording.
private struct RecordingMenuBarIcon: View {
    let since: Date
    @StateObject private var clock = SecondsClock()

    var body: some View {
        Image(nsImage: MenuBarIcon.recording(elapsed(since, clock.now)))
    }
}

/// Publishes the time once a second.
@MainActor
final class SecondsClock: ObservableObject {
    @Published private(set) var now = Date()
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
    }
}

/// Makes Mossad behave like a normal app from the Dock: a click on its icon opens the window, and starting it
/// by hand does too. A start at login stays quiet in the menu bar.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `kill` and `pkill` (an install) quit like Quit does, so a live call ends cleanly.
    private var terminateSignal: DispatchSourceSignal?

    func applicationDidBecomeActive(_ notification: Notification) {
        // A key stored by another process (`--import-keys`) shows when the owner comes back.
        AppController.current?.keysChanged()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { Self.quit() } }
        source.resume()
        terminateSignal = source
        let event = NSAppleEventManager.shared().currentAppleEvent
        // A switch of profile opens the window, also in the first minutes after the Mac started.
        let switched = CommandLine.arguments.contains("--switched")
        let atLogin = !switched && (event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil
            // Login items started by the system do not always say so; a start in the first minutes after
            // booting is one of them.
            || ProcessInfo.processInfo.systemUptime < 180)
        // `--background`: a restart after an update, which must not pull the owner away from their work.
        // Rehearsal opens straight into setup, every time.
        if Rehearsal.isOn, !CommandLine.arguments.contains("--ui-preview") {
            DispatchQueue.main.async { AppController.current?.openOnboarding() }
            return
        }
        guard !atLogin, !CommandLine.arguments.contains("--ui-preview"), !CommandLine.arguments.contains("--open-window"),
              !CommandLine.arguments.contains("--background") else { return }
        DispatchQueue.main.async { AppController.current?.open(AppController.current?.section ?? .meetings) }
    }

    /// Quit, logout, or a restart during a call ends the recording cleanly first, with no question. After 3 s the
    /// app quits anyway; the next launch recovers what reached the disk.
    /// Quits also with a sheet open: a window with a sheet attached keeps `terminate` from going on, so a quit
    /// from the system or a switch of profile would wait for a click on the sheet.
    @MainActor
    static func quit() {
        AppController.current?.profileSheet = nil
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // An answer to a card that is on its way to the disk gets there.
        AppController.answerWriter.sync {}
        guard let controller = AppController.current, controller.isRecording else { return .terminateNow }
        Log.info("Quit during a call: ending the recording first")
        quitPending = true
        controller.endCallForQuit { Task { @MainActor in self.finishQuit() } }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            self.finishQuit()
        }
        return .terminateLater
    }

    private var quitPending = false

    /// The workers of the other profiles stop with this app: `stopping` in the file and SIGTERM, no wait.
    func applicationWillTerminate(_ notification: Notification) {
        AppController.current?.workers?.quit()
    }

    private func finishQuit() {
        guard quitPending else { return }
        quitPending = false
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppController.current?.open(AppController.current?.section ?? .meetings)
        return false
    }
}
