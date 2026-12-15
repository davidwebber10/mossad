#if os(macOS)
import XCTest
@testable import MossadCore

final class AutomatedBrowserTests: XCTestCase {
    private let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

    func testACopyStartedByATestToolIsAutomated() {
        for option in ["--remote-debugging-pipe", "--enable-automation", "--headless", "--headless=new",
                       "--user-data-dir=/var/folders/ab/T/playwright_chromiumdev_profile-4JV2k5",
                       "--user-data-dir=/var/folders/ab/T/puppeteer_dev_chrome_profile-x1"] {
            XCTAssertTrue(AutomatedBrowser.isAutomated(arguments: [chrome, "--no-first-run", option]), option)
        }
    }

    /// A debugging port alone is also how an owner lets a tool into their own Chrome.
    func testTheOwnersCopyIsNot() {
        for options in [[], ["--restart"], ["--remote-debugging-port=9222"], ["--profile-directory=Default"],
                        ["--user-data-dir=/Users/avery/Chrome Work"], ["https://example.com/?q=--headless"]] {
            XCTAssertFalse(AutomatedBrowser.isAutomated(arguments: [chrome] + options), "\(options)")
        }
    }

    func testAutomatedCopiesAreLeftOut() {
        let arguments = [1: [chrome, "--restart"], 2: [chrome, "--remote-debugging-pipe"]]
        XCTAssertEqual(AutomatedBrowser.owners([1, 2]) { arguments[$0] }, [1])
    }

    func testACopyWhoseArgumentsCannotBeReadIsTheOwners() {
        let arguments = [2: [chrome, "--remote-debugging-pipe"]]
        XCTAssertEqual(AutomatedBrowser.owners([1, 2]) { arguments[$0] }, [1])
        XCTAssertEqual(AutomatedBrowser.owners([1, 3]) { arguments[$0] }, [1, 3])
    }

    /// With no other copy the browser is read as before: leaving out every copy would say that it does not run.
    func testWhenEveryCopyIsAutomatedAllStay() {
        XCTAssertEqual(AutomatedBrowser.owners([1, 2]) { _ in [self.chrome, "--headless"] }, [1, 2])
        XCTAssertEqual(AutomatedBrowser.owners([Int]()) { _ in nil }, [])
    }
}

final class ProcessArgumentsTests: XCTestCase {
    private func buffer(count: Int32, _ text: String) -> [UInt8] {
        withUnsafeBytes(of: count) { Array($0) } + Array(text.utf8)
    }

    func testArgumentsAreReadAndTheEnvironmentIsNot() {
        let raw = buffer(count: 3, "/bin/tool\0\0\0\0tool\0\0--flag\0HOME=/Users/avery\0--headless\0")
        XCTAssertEqual(ProcessArguments.parse(raw), ["tool", "", "--flag"])
    }

    func testACutBufferIsUnknown() {
        XCTAssertNil(ProcessArguments.parse([]))
        XCTAssertNil(ProcessArguments.parse([1, 0]))
        XCTAssertNil(ProcessArguments.parse(buffer(count: 3, "/bin/tool\0\0tool\0--fl")))
        XCTAssertNil(ProcessArguments.parse(buffer(count: 0, "/bin/tool\0")))
    }

    func testARealProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        XCTAssertEqual(ProcessArguments.read(pid: process.processIdentifier)?.last, "30")
    }

    func testAGoneProcessIsUnknown() {
        XCTAssertNil(ProcessArguments.read(pid: 99_999_999))
    }
}

final class DirectTabReadTests: XCTestCase {
    private let chrome = "com.google.Chrome"

    private func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for item in items { list.insert(item, at: 0) }
        return list
    }
    private func texts(_ windows: [[String]]) -> NSAppleEventDescriptor {
        list(windows.map { list($0.map { NSAppleEventDescriptor(string: $0) }) })
    }
    private func numbers(_ values: [Int32]) -> NSAppleEventDescriptor { list(values.map { NSAppleEventDescriptor(int32: $0) }) }

    func testTheOwnersOneCopyIsAskedByItself() {
        XCTAssertEqual(DirectTabRead.target(browserBundleID: chrome, copies: [7, 9], owners: [7]), 7)
    }

    /// One copy is read as before. Two copies of the owner, and a browser with other words for its tabs, too.
    func testOtherwiseTheScriptAsks() {
        XCTAssertNil(DirectTabRead.target(browserBundleID: chrome, copies: [7], owners: [7]))
        XCTAssertNil(DirectTabRead.target(browserBundleID: chrome, copies: [7, 8, 9], owners: [7, 8]))
        XCTAssertNil(DirectTabRead.target(browserBundleID: "com.apple.Safari", copies: [7, 9], owners: [7]))
        XCTAssertNil(DirectTabRead.target(browserBundleID: "company.thebrowser.Browser", copies: [7, 9], owners: [7]))
    }

    func testTheSelectedTabOfTheFrontWindowIsActive() {
        let tabs = DirectTabRead.tabs(active: numbers([2, 1]), urls: texts([["https://a.example", "https://b.example"], ["https://c.example"]]),
                                      titles: texts([["A", "B\tb\nb"], ["C"]]))
        XCTAssertEqual(tabs, [BrowserTab(url: "https://a.example", title: "A", isActive: false),
                              BrowserTab(url: "https://b.example", title: "B\tb\nb", isActive: true),
                              BrowserTab(url: "https://c.example", title: "C", isActive: false)])
    }

    func testNoWindowIsAnEmptyList() {
        XCTAssertEqual(DirectTabRead.tabs(active: numbers([]), urls: texts([]), titles: texts([])), [])
    }

    /// A tab or a window that opened or closed between the questions: the next read is sure again.
    func testListsThatDoNotAgreeAreUnknown() {
        XCTAssertNil(DirectTabRead.tabs(active: numbers([1]), urls: texts([["a", "b"]]), titles: texts([["A"]])))
        XCTAssertNil(DirectTabRead.tabs(active: numbers([1]), urls: texts([["a"], ["b"]]), titles: texts([["A"], ["B"]])))
        XCTAssertNil(DirectTabRead.tabs(active: numbers([1]), urls: NSAppleEventDescriptor(string: "a"), titles: texts([["A"]])))
    }

    private var missing: NSAppleEventDescriptor { NSAppleEventDescriptor(typeCode: 0x6D73_6E67) }

    /// One empty tab must not make every other tab unknown: a tab with no address holds no page, so no call.
    func testATabWithNoAddressOrTitleIsEmpty() {
        let urls = list([list([missing, NSAppleEventDescriptor(string: "https://a.example")])])
        let titles = list([list([missing, missing])])
        XCTAssertEqual(DirectTabRead.tabs(active: numbers([2]), urls: urls, titles: titles),
                       [BrowserTab(url: "", title: "", isActive: false), BrowserTab(url: "https://a.example", title: "", isActive: true)])
    }

    /// A Meet tab with no title would read as "left the meeting", which nobody knows.
    func testAMeetingTabWithNoTitleIsUnknown() {
        let urls = list([list([NSAppleEventDescriptor(string: "https://meet.google.com/abc-defg-hij")])])
        XCTAssertNil(DirectTabRead.tabs(active: numbers([1]), urls: urls, titles: list([list([missing])])))
    }

    func testADirectAnswerIsTheOwnersOwn() {
        let tab = BrowserTab(url: "https://a.example", title: "A", isActive: true)
        let read = BrowserTabProbe.read(direct: { [tab] }, scripted: { XCTFail("asked twice"); return nil })
        XCTAssertEqual(read.tabs, [tab])
        XCTAssertTrue(read.isOwners)
    }

    /// A tab that opened between two questions: the same copy is asked once more.
    func testADirectReadThatFailsOnceIsAskedAgain() {
        var asked = 0
        let read = BrowserTabProbe.read(direct: { asked += 1; return asked == 1 ? nil : [] }, scripted: { XCTFail("asked the script"); return nil })
        XCTAssertEqual(read.tabs, [])
        XCTAssertTrue(read.isOwners)
    }

    /// The script's list may be another copy's.
    func testAFailedDirectReadAsksTheScript() {
        let tab = BrowserTab(url: "https://a.example", title: "A", isActive: true)
        for direct in [nil, { nil }] as [(() -> [BrowserTab]?)?] {
            let read = BrowserTabProbe.read(direct: direct, scripted: { [tab] })
            XCTAssertEqual(read.tabs, [tab])
            XCTAssertFalse(read.isOwners)
        }
    }

    /// A hung browser is not asked a second time in one read.
    func testASlowDirectReadDoesNotAskTheScript() {
        var time = Date(timeIntervalSince1970: 0)
        let read = BrowserTabProbe.read(direct: { time += 3; return nil }, scripted: { XCTFail("asked twice"); return [] }, now: { time })
        XCTAssertNil(read.tabs)
    }

    func testAProcessThatDoesNotAnswerIsUnknown() {
        XCTAssertNil(DirectTabRead.tabs(pid: 99_999_999, timeout: 1))
    }
}
#endif
