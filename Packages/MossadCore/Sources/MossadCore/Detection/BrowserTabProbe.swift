#if os(macOS)
// Call detection and capture use macOS-only APIs; the iPhone app reads meetings only.
import AppKit
import Foundation

/// Reads every tab's URL and title from a running browser via AppleScript.
public final class BrowserTabProbe: BrowserTabProbing, @unchecked Sendable {
    /// After a failed or slow read, a browser is not asked again for a while (unknown meanwhile), so a hung
    /// browser cannot hold the main thread on every tick. Short at first, so one hiccup does not delay a call start.
    static let backoff: [TimeInterval] = [4, 10, 30]
    static let slowRead: TimeInterval = 3
    private let lock = NSLock()
    private var skipUntil: [String: Date] = [:]
    private var failures: [String: Int] = [:]
    private var blocked: Set<String> = []
    /// Browsers whose owner's copy is asked by its process, because a test tool's copy runs too.
    private var direct: Set<String> = []

    public init() {}

    public func tabs(browserBundleID: String) -> [BrowserTab]? {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: browserBundleID)
        guard !copies.isEmpty,
              lock.withLock({ (skipUntil[browserBundleID] ?? .distantPast) <= Date() }) else { return nil }
        let allowed = Self.canAutomate(browserBundleID)
        // Log only when the state changes, so a missing grant shows once instead of on every tick.
        let changed = lock.withLock { allowed ? blocked.remove(browserBundleID) != nil : blocked.insert(browserBundleID).inserted }
        if changed { Log.info("Automation for \(browserBundleID) \(allowed ? "allowed" : "not allowed; its tabs are unknown")") }
        guard allowed else { return nil }
        let owners = AutomatedBrowser.owners(copies) { ProcessArguments.read(pid: $0.processIdentifier) }
        let direct = DirectTabRead.target(browserBundleID: browserBundleID, copies: copies.map(\.processIdentifier),
                                          owners: owners.map(\.processIdentifier))
        let began = Date()
        let read = Self.read(direct: direct.map { pid in { DirectTabRead.tabs(pid: pid, timeout: Self.slowRead) } },
                             scripted: { scriptedTabs(browserBundleID) })
        noteRead(browserBundleID, failed: read.tabs == nil || Date().timeIntervalSince(began) > Self.slowRead)
        if direct != nil, !read.isOwners { Log.debug("The owner's copy of \(browserBundleID) did not answer by its process") }
        guard let list = read.tabs else { return nil }
        noteDirect(browserBundleID, read.isOwners)
        if read.isOwners { return list }
        // Counted after the read: a copy that started meanwhile may be the one that answered.
        let count = max(copies.count, NSRunningApplication.runningApplications(withBundleIdentifier: browserBundleID).count)
        let trusted = MeetingMatcher.trustedTabs(list, browserCopies: count)
        if trusted == nil { Log.debug("\(count) copies of \(browserBundleID) are running; a list with no meeting is unknown") }
        return trusted
    }

    /// The owner's copy by its process when there is one to ask, else the script. A direct read that failed at once
    /// (a tab opened between two questions) is tried once more, then the script asks; a slow one is not asked again.
    /// `isOwners` is true when the list is surely the owner's copy's.
    static func read(direct: (() -> [BrowserTab]?)?, scripted: () -> [BrowserTab]?,
                     now: () -> Date = { Date() }) -> (tabs: [BrowserTab]?, isOwners: Bool) {
        guard let direct else { return (scripted(), false) }
        let began = now()
        func isQuick() -> Bool { now().timeIntervalSince(began) < 1 }
        if let tabs = direct() ?? (isQuick() ? direct() : nil) { return (tabs, true) }
        return (isQuick() ? scripted() : nil, false)
    }

    /// Asks by app ID. With more than one copy running, any of them may answer.
    private func scriptedTabs(_ browserBundleID: String) -> [BrowserTab]? {
        let source = Self.script(browserBundleID: browserBundleID)
        let output = onMain { () -> String? in
            // Compiled once per browser, so each later read costs the main thread only the Apple events.
            let script = CompiledScripts.shared[browserBundleID] ?? NSAppleScript(source: source)
            var error: NSDictionary?
            let result = script?.executeAndReturnError(&error)
            if let error { Log.debug("Tab probe \(browserBundleID) failed: \(error)") }
            CompiledScripts.shared[browserBundleID] = error == nil ? script : nil
            return result?.stringValue
        } ?? nil
        return output.map(Self.parse)
    }

    private func noteRead(_ browserBundleID: String, failed: Bool) {
        lock.withLock {
            if failed {
                let n = (failures[browserBundleID] ?? 0) + 1
                failures[browserBundleID] = n
                skipUntil[browserBundleID] = Date().addingTimeInterval(Self.backoff[min(n, Self.backoff.count) - 1])
            } else {
                failures[browserBundleID] = nil
            }
        }
    }

    private func noteDirect(_ browserBundleID: String, _ isDirect: Bool) {
        let changed = lock.withLock { isDirect ? direct.insert(browserBundleID).inserted : direct.remove(browserBundleID) != nil }
        if changed { Log.info("\(browserBundleID) is read by \(isDirect ? "the process of the owner's copy, since a test tool's copy runs too" : "its app ID again")") }
    }

    public func automationDenied(browserBundleID: String) -> Bool {
        lock.withLock { blocked.contains(browserBundleID) }
    }
}

extension BrowserTabProbe {
    /// One line per tab: the URL, the title, and "1" for the selected tab of the front window, split by tab characters.
    static func parse(_ output: String) -> [BrowserTab] {
        output.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            // Titles may contain tabs: the URL is first and the active flag is last.
            let title = parts.count > 2 ? parts[1..<(parts.count - 1)].joined(separator: "\t") : (parts.count > 1 ? parts[1] : "")
            return BrowserTab(url: parts.first ?? "", title: title, isActive: parts.count > 2 && parts.last == "1")
        }
    }

    static func script(browserBundleID: String) -> String {
        let safari = browserBundleID == "com.apple.Safari"
        let arc = browserBundleID.lowercased() == "company.thebrowser.browser"
        let titleProperty = safari ? "name" : "title"
        // Each browser names the selected tab its own way: Chrome and its family give its index, Safari its tab,
        // and Arc its tab with an id (Arc has no `active tab index`).
        let readActive: String
        let isActive: String
        if safari {
            readActive = "set ai to index of current tab of w"
            isActive = "i = ai"
        } else if arc {
            readActive = "set ai to id of active tab of w\n                set ids to id of every tab of w"
            isActive = "(item i of ids) = ai"
        } else {
            readActive = "set ai to active tab index of w"
            isActive = "i = ai"
        }
        // Only the selected tab of the front window counts as active. A short timeout keeps a busy
        // browser from holding the main thread (the default Apple event timeout is two minutes).
        // Inside the tell block `tab` means the browser's tab class, so the separators are made before it.
        return """
        set sep to character id 9
        set nl to character id 10
        with timeout of 3 seconds
            tell application id "\(browserBundleID)"
                set out to ""
                set wi to 0
                repeat with w in windows
                    set wi to wi + 1
                    \(readActive)
                    set urls to URL of every tab of w
                    set titles to \(titleProperty) of every tab of w
                    repeat with i from 1 to count of urls
                        set flag to "0"
                        if wi = 1 and \(isActive) then set flag to "1"
                        set out to out & (item i of urls) & sep & (item i of titles) & sep & flag & nl
                    end repeat
                end repeat
                return out
            end tell
        end timeout
        """
    }

    /// True when Automation for this browser is already allowed. Never shows a prompt, so the probe
    /// cannot wait on a consent dialog nobody answers. Settings asks for the permission.
    static func canAutomate(_ bundleID: String) -> Bool {
        guard let target = NSAppleEventDescriptor(bundleIdentifier: bundleID).aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, false) == noErr
    }
}

@MainActor private enum CompiledScripts {
    static var shared: [String: NSAppleScript] = [:]
}

/// NSAppleScript must run on the main thread. Detection never waits more than `timeout` for it: a busy
/// or stuck main thread makes the answer unknown (nil) instead of stopping detection.
func onMain<T: Sendable>(timeout: TimeInterval = 5, _ body: @escaping @MainActor () -> T) -> T? {
    if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
    let result = MainResult<T>()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
        // Nobody waits for an answer that comes after the timeout, so the work is not done at all.
        guard !result.abandoned else { return }
        result.value = MainActor.assumeIsolated { body() }
        done.signal()
    }
    guard done.wait(timeout: .now() + timeout) == .success else {
        result.abandoned = true
        Log.error("Main thread did not answer within \(Int(timeout)) s; tabs are unknown")
        return nil
    }
    return result.value
}

/// Written on the main thread before the semaphore signals, read after the wait.
private final class MainResult<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T?
    private var _abandoned = false
    var value: T? {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
    var abandoned: Bool {
        get { lock.withLock { _abandoned } }
        set { lock.withLock { _abandoned = newValue } }
    }
}
#endif
