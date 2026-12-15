#if os(macOS)
import AppKit

/// Which running copies of a browser are the owner's. A test tool (Playwright, Puppeteer, ChromeDriver) starts a
/// second copy of Chrome with the same app ID, and what that copy shows says nothing about the owner's call.
enum AutomatedBrowser {
    /// True when the launch arguments are a test tool's. `--remote-debugging-port` alone is not one: an owner can
    /// start their own Chrome with it, to let a tool in.
    static func isAutomated(arguments: [String]) -> Bool {
        arguments.dropFirst().contains { argument in
            if ["--remote-debugging-pipe", "--enable-automation", "--headless"].contains(argument) { return true }
            if argument.hasPrefix("--headless=") { return true }
            guard argument.hasPrefix("--user-data-dir=") else { return false }
            return argument.contains("playwright_") || argument.contains("puppeteer_")
        }
    }

    /// The copies that are not a test tool's. One whose arguments cannot be read is the owner's, and when every
    /// copy is a test tool's all of them stay, so the browser is read as if there were no such rule.
    static func owners<Copy>(_ copies: [Copy], arguments: (Copy) -> [String]?) -> [Copy] {
        guard copies.count > 1 else { return copies }
        let owners = copies.filter { !(arguments($0).map(isAutomated) ?? false) }
        return owners.isEmpty ? copies : owners
    }

    /// The running copies of an app to read. Only a browser's are filtered.
    static func ownersCopies(bundleID: String) -> [NSRunningApplication] {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        switch MeetingMatcher.appKind(bundleID: bundleID) {
        case .browser, .unreadableBrowser: return owners(copies) { ProcessArguments.read(pid: $0.processIdentifier) }
        default: return copies
        }
    }
}

/// The launch arguments of a process of the same user. They can hold anything, so they are never logged.
enum ProcessArguments {
    static func read(pid: pid_t) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(Array(buffer.prefix(size)))
    }

    /// The kernel's form: the number of arguments, the program's path, zero bytes, each argument with a zero byte
    /// after it, then the environment, which is not read. Nil when it is cut short.
    static func parse(_ buffer: [UInt8]) -> [String]? {
        let head = MemoryLayout<Int32>.size
        guard buffer.count > head else { return nil }
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard count > 0, let pathEnd = buffer[head...].firstIndex(of: 0),
              var at = buffer[pathEnd...].firstIndex(where: { $0 != 0 }) else { return nil }
        var arguments: [String] = []
        while arguments.count < count {
            guard at < buffer.count, let end = buffer[at...].firstIndex(of: 0) else { return nil }
            arguments.append(String(decoding: buffer[at..<end], as: UTF8.self))
            at = end + 1
        }
        return arguments
    }
}
#endif
