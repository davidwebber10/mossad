#if os(macOS)
import AppKit

/// Asks one process of Chrome, or of a browser of its family, for its tabs. AppleScript can name a browser only by
/// its app ID, and with two copies running either one may answer. These are the script's questions as Apple events
/// to a process ID; the permission is the same, since macOS keeps it by app.
enum DirectTabRead {
    /// The process to ask: the owner's one copy, when a test tool's copies run beside it. Nil when the script asks
    /// as before: one copy, two copies of the owner, or a browser with other words for its tabs.
    static func target(browserBundleID: String, copies: [pid_t], owners: [pid_t]) -> pid_t? {
        guard copies.count > 1, owners.count == 1 else { return nil }
        let id = browserBundleID.lowercased()
        return id == "com.apple.safari" || id == "company.thebrowser.browser" ? nil : owners[0]
    }

    /// Nil when the process does not answer all three questions within `timeout`.
    static func tabs(pid: pid_t, timeout: TimeInterval) -> [BrowserTab]? {
        let deadline = Date().addingTimeInterval(timeout)
        func get(_ name: String, of object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
            let left = deadline.timeIntervalSinceNow
            guard left > 0, let wanted = property(name, of: object) else { return nil }
            let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"),
                                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(wanted, forKeyword: code("----"))
            let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: left)
            return reply?.paramDescriptor(forKeyword: code("----"))
        }
        guard let windows = every("cwin", of: .null()), let tabs = every("CrTb", of: windows),
              let active = get("acTI", of: windows), let urls = get("URL ", of: tabs), let titles = get("pnam", of: tabs) else { return nil }
        return Self.tabs(active: active, urls: urls, titles: titles)
    }

    /// The answers as one list: the selected tab's number of each window, and the addresses and titles of each
    /// window's tabs. Nil when they do not agree, as when a tab closed between two questions.
    static func tabs(active: NSAppleEventDescriptor, urls: NSAppleEventDescriptor, titles: NSAppleEventDescriptor) -> [BrowserTab]? {
        guard let active = items(active), let urls = texts(urls), let titles = texts(titles),
              urls.count == active.count, urls.map(\.count) == titles.map(\.count) else { return nil }
        var tabs: [BrowserTab] = []
        for window in urls.indices {
            for tab in urls[window].indices {
                // Only the selected tab of the front window counts as active.
                let isActive = window == 0 && Int(active[0].int32Value) == tab + 1
                let url = urls[window][tab] ?? ""
                // A meeting's title says whether the call goes on, so one that is missing is not an empty one.
                if titles[window][tab] == nil, MeetingMatcher.platform(forTabURL: url) != nil { return nil }
                tabs.append(BrowserTab(url: url, title: titles[window][tab] ?? "", isActive: isActive))
            }
        }
        return tabs
    }

    /// Each window's texts; nil in place of a value that the browser does not have.
    private static func texts(_ windows: NSAppleEventDescriptor) -> [[String?]]? {
        guard let windows = items(windows) else { return nil }
        var all: [[String?]] = []
        for window in windows {
            guard let tabs = items(window) else { return nil }
            all.append(tabs.map { [typeUnicodeText, typeUTF8Text, typeText].contains($0.descriptorType) ? $0.stringValue : nil })
        }
        return all
    }

    private static func items(_ list: NSAppleEventDescriptor) -> [NSAppleEventDescriptor]? {
        guard list.descriptorType == typeAEList else { return nil }
        // The items of a descriptor count from 1.
        return (0..<list.numberOfItems).compactMap { list.atIndex($0 + 1) }
    }

    private static func every(_ type: String, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        var all = code("all ")
        guard let ordinal = NSAppleEventDescriptor(descriptorType: code("abso"), bytes: &all, length: MemoryLayout<OSType>.size) else { return nil }
        return object(type, form: "indx", ordinal, of: container)
    }

    private static func property(_ name: String, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        object("prop", form: "prop", NSAppleEventDescriptor(typeCode: code(name)), of: container)
    }

    private static func object(_ type: String, form: String, _ key: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(type)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj "))
    }

    /// A four-letter code of the browser's scripting dictionary.
    private static func code(_ letters: String) -> OSType { letters.utf8.reduce(0) { $0 << 8 | OSType($1) } }
}
#endif
