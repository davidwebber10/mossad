import XCTest
import CoreAudio
@testable import MossadCore

final class FakeMic: MicUsageProbing {
    var list: [AudioProcess] = []
    /// The list itself cannot be read.
    var unreadable = false
    var callActiveSeen: [Bool] = []
    var forgets = 0
    func forget() { forgets += 1 }
    func processes() -> [AudioProcess] { list }
    func scan(callActive: Bool) -> [AudioProcess]? {
        callActiveSeen.append(callActive)
        return unreadable ? nil : list
    }
}

final class FakeTabs: BrowserTabProbing {
    var tabs: [String: [BrowserTab]] = [:]
    var queried: [String] = []
    var unreadable: Set<String> = []
    var denied: Set<String> = []
    func tabs(browserBundleID: String) -> [BrowserTab]? {
        queried.append(browserBundleID)
        if unreadable.contains(browserBundleID) || denied.contains(browserBundleID) { return nil }
        return tabs[browserBundleID] ?? []
    }
    func automationDenied(browserBundleID: String) -> Bool { denied.contains(browserBundleID) }
}

final class FakeMute: MuteProbing {
    var labels: [String]? = nil
    var calls = 0
    var lastMeetingID: String?
    var paces: [MuteReadPace] = []
    func labels(bundleID: String, platform: Platform, meetingID: String?, pace: MuteReadPace) -> [String]? {
        paces.append(pace)
        return labels(bundleID: bundleID, platform: platform, meetingID: meetingID)
    }
    func labels(bundleID: String, platform: Platform, meetingID: String?) -> [String]? {
        calls += 1
        lastMeetingID = meetingID
        return labels
    }
}

final class FakeWindows: WindowTitleProbing {
    var titles: [String: [String]] = [:]
    /// The titles of the copies that answered, when another copy did not (so `titles` is unknown).
    var answered: [String: [String]] = [:]
    var running: Set<String> = []
    var answeredReads = 0
    func windowTitles(bundleID: String) -> [String]? { titles[bundleID] }
    func answeredWindowTitles(bundleID: String) -> [String]? {
        answeredReads += 1
        return answered[bundleID] ?? titles[bundleID]
    }
    func isRunning(bundleID: String) -> Bool { running.contains(bundleID) }
}

final class ChangeBox: @unchecked Sendable {
    var changes: [Bool] = []
}

final class CallLog: @unchecked Sendable {
    var events: [DetectorEvent] = []
    var links: [String?] = []
    var forced: [Bool] = []
    var stopped: [StoppedCall?] = []
}

final class DetectionServiceTests: XCTestCase {
    let mic = FakeMic()
    let tabs = FakeTabs()
    let windows = FakeWindows()
    lazy var service = DetectionService(mic: mic, tabs: tabs, windows: windows)
    let now = Date(timeIntervalSince1970: 2_000_000)

    func proc(_ id: AudioObjectID, _ bundle: String, input: Bool?, output: Bool? = true) -> AudioProcess {
        AudioProcess(objectID: id, pid: pid_t(id), bundleID: bundle, isRunningInput: input, isRunningOutput: output)
    }

    /// Unknown is not false: a mic state that cannot be read keeps a Meet call, which a released mic ends in 6 s.
    func testAMicStateThatCannotBeReadDoesNotEndTheCall() {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        mic.list = [proc(1, chrome, input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertEqual(events.count, 1)
        mic.list = [proc(1, chrome, input: nil, output: nil)]
        for i in 1...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1, "the call must go on while the mic state is unknown")
        mic.unreadable = true
        for i in 11...20 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1, "the call must go on while the list is unknown")
        mic.unreadable = false
        mic.list = [proc(1, chrome, input: false)]
        for i in 21...26 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 2, "a known released mic ends the call")
    }

    func testAnUnknownMicStateNeverStartsACall() {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        mic.list = [proc(1, chrome, input: nil)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertTrue(events.isEmpty)
    }

    func testTheScanLearnsWhetherACallRuns() {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        mic.list = [proc(1, chrome, input: true)]
        service.tick(at: now)
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(mic.callActiveSeen, [false, true])
    }

    func testOneProcessThatRunsWinsOverOneThatIsUnknown() {
        XCTAssertEqual(DetectionService.anyRunning([nil, true]), true)
        XCTAssertNil(DetectionService.anyRunning([false, nil]))
        XCTAssertEqual(DetectionService.anyRunning([false, false]), false)
        XCTAssertEqual(DetectionService.anyRunning([]), false)
    }

    /// While the owner is muted the probe must look for a lost button often enough for the 10 s rule.
    func testTheMuteCheckTellsTheProbeWhenTheLastStateIsMuted() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        mic.list = [proc(1, chrome, input: true)]
        s.tick(at: now)
        mute.labels = ["Turn off microphone"]
        s.checkMute(at: now)
        mute.labels = ["Turn on microphone"]
        s.checkMute(at: now.addingTimeInterval(3))
        mute.labels = nil
        s.checkMute(at: now.addingTimeInterval(4))
        XCTAssertEqual(mute.paces, [.backoff, .backoff, .whileMuted])
    }

    /// The idle Teams check has its own 10 s pace; it must not push the probe's walks further apart.
    func testTheIdleTeamsCheckDoesNotCountForTheBackoff() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.titles[teams] = ["Chat | Microsoft Teams"]
        windows.running = [teams]
        mic.list = [proc(4, teams, input: false, output: true)]
        s.tick(at: now)
        XCTAssertEqual(mute.paces, [.callerPaced])
    }

    func testAResetAlsoClearsWhatTheMicProbeRemembers() {
        service.reset()
        XCTAssertEqual(mic.forgets, 1)
    }

    // MARK: Tab reads outside a call

    private func dictationInChrome() -> String {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://example.com/notes", title: "Notes", isActive: true)]
        windows.titles[chrome] = ["Notes"]
        mic.list = [proc(1, chrome, input: true)]
        return chrome
    }

    /// A browser that used the mic for dictation was asked for its tabs every 2 s for as long as that lasted.
    func testANoMeetingAnswerOutsideACallHoldsForTenSeconds() {
        let chrome = dictationInChrome()
        for i in 0..<5 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(tabs.queried, [chrome], "one read for the ticks at 0, 2, 4, 6, and 8 s")
        service.tick(at: now.addingTimeInterval(10))
        XCTAssertEqual(tabs.queried.count, 2)
    }

    func testTheTabsAreReadAgainAtOnceWhenTheMicStopsAndStarts() {
        let chrome = dictationInChrome()
        service.tick(at: now)
        mic.list = [proc(1, chrome, input: false)]
        service.tick(at: now.addingTimeInterval(2))
        mic.list = [proc(1, chrome, input: true)]
        service.tick(at: now.addingTimeInterval(4))
        XCTAssertEqual(tabs.queried.count, 2)
    }

    /// The owner joins a call in the browser that already used the mic: the window title changes, so the next
    /// tick reads the tabs and the call starts with no wait.
    func testACallThatStartsDuringOtherMicUseIsSeenAtTheNextTick() {
        let chrome = dictationInChrome()
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        windows.titles[chrome] = ["Meet - abc-defg-hij"]
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now.addingTimeInterval(2))])
    }

    func testAnUnreadableAnswerIsNotHeld() {
        let chrome = dictationInChrome()
        tabs.unreadable = [chrome]
        service.tick(at: now)
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(tabs.queried.count, 2, "unknown is asked again; the probe has its own backoff")
    }

    func testAfterACallTheTabsAreReadAgainAtOnce() {
        let chrome = dictationInChrome()
        service.tick(at: now)
        service.reset()
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(tabs.queried.count, 2)
    }

    /// An in-person recording owns the mic, so the tick skips the Core Audio scan it would throw away.
    func testASuspendedServiceDoesNotScan() {
        final class CountingMic: MicUsageProbing { var calls = 0; func processes() -> [AudioProcess] { calls += 1; return [] } }
        let counting = CountingMic()
        let s = DetectionService(mic: counting, tabs: tabs, windows: windows)
        s.isSuspended = true
        s.tick(at: now)
        XCTAssertEqual(counting.calls, 0)
        s.isSuspended = false
        s.tick(at: now)
        XCTAssertEqual(counting.calls, 1)
    }

    /// The Teams app's window titles do not say whether a meeting is open, but its meeting controls do: the mute
    /// button is there for the whole call and gone when you leave. A call used to run on for 3 minutes after it ended.
    func testTheTeamsAppCallEndsWhenItsMeetingControlsGo() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.titles[teams] = ["Weekly sync | Dana Lee"]
        windows.running = [teams]
        mic.list = [proc(4, teams, input: true)]
        mute.labels = ["Mute mic", "Myself video, Dana Lee, Unmuted"]
        var events: [DetectorEvent] = []
        s.onEvent = { events.append($0) }
        s.tick(at: now)
        XCTAssertEqual(s.snapshot(at: now).candidates.first?.meetingPresent, true)
        s.tick(at: now.addingTimeInterval(1))
        // You left: the mic is released and the controls are gone.
        mic.list = [proc(4, teams, input: false)]
        mute.labels = []
        windows.titles[teams] = []
        s.tick(at: now.addingTimeInterval(2))
        s.tick(at: now.addingTimeInterval(4))
        XCTAssertEqual(events.count, 2)
        if case .ended = events.last {} else { XCTFail("the call should have ended") }
    }

    /// Muted with the mic released, the controls are still there: still in the call.
    func testATeamsCallWithItsControlsStaysOpenWhileTheMicIsIdle() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.running = [teams]
        mic.list = [proc(4, teams, input: true)]
        mute.labels = ["Unmute mic"]
        var events: [DetectorEvent] = []
        s.onEvent = { events.append($0) }
        s.tick(at: now)
        mic.list = [proc(4, teams, input: false)]
        for i in 1...150 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1)
    }

    func testSnapshotGroupsBrowserHelpersUnderBaseBrowser() {
        mic.list = [proc(1, "com.google.Chrome", input: false), proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        let s = service.snapshot(at: now)
        XCTAssertEqual(s.candidates, [MeetingCandidate(platform: .meet, bundleID: "com.google.Chrome", micActive: true, meetingPresent: true, outputActive: true)])
    }

    func testStartedCallKeepsTheMeetingIDOfTheActiveTab() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [
            BrowserTab(url: "https://meet.google.com/xyz-wxyz-xyz", title: "Meet - xyz-wxyz-xyz"),
            BrowserTab(url: "https://meet.google.com/meet/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true),
        ]
        service.tick(at: now)
        XCTAssertEqual(service.meetingID, "abc-defg-hij")
    }

    func testMuteChangesAreReportedDuringACall() {
        let mute = FakeMute()
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        var changes: [Bool] = []
        service.onMuteChange = { changes.append($0) }
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        mute.labels = ["Turn off microphone"]
        service.tick(at: now)
        service.checkMute(at: now)
        XCTAssertEqual(mute.lastMeetingID, "abc-defg-hij", "the probe reads the window of this call")
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now.addingTimeInterval(4))
        service.checkMute(at: now.addingTimeInterval(8))
        mute.labels = ["Leave call"]  // unknown for a moment: no change
        service.checkMute(at: now.addingTimeInterval(9))
        mute.labels = ["Turn off microphone"]
        service.checkMute(at: now.addingTimeInterval(10))
        XCTAssertEqual(changes, [false, true, false])
    }

    func testNoMuteChecksOutsideACall() {
        let mute = FakeMute()
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        service.tick(at: now)
        service.checkMute(at: now)
        XCTAssertEqual(mute.calls, 0)
    }

    private func meetCall(_ mute: FakeMute) -> (DetectionService, () -> [Bool]) {
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let box = ChangeBox()
        service.onMuteChange = { box.changes.append($0) }
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        service.tick(at: now)
        return (service, { box.changes })
    }

    /// While muted the state is read each second, so an unmute is seen within about a second, not four.
    func testWhileMutedTheStateIsReadEachSecond() {
        let mute = FakeMute()
        let (service, _) = meetCall(mute)
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now)
        mute.calls = 0
        for s in 1...6 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(mute.calls, 6)
        mute.labels = ["Turn off microphone"]
        service.checkMute(at: now.addingTimeInterval(7))
        mute.calls = 0
        for s in 8...13 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(mute.calls, 2, "unmuted, every 3 s is enough")
    }

    /// The owner muted, then selected another tab and unmuted from a headset: the state turned unknown and the
    /// mic stayed muted for the rest of the call. Unknown for more than 10 s now means unmuted.
    func testMutedThatTurnsUnknownBecomesUnmuted() {
        let mute = FakeMute()
        let (service, changes) = meetCall(mute)
        var times: [Date?] = []
        service.onMuteChangeAt = { _, seen in times.append(seen) }
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now)
        service.checkMute(at: now.addingTimeInterval(1))
        mute.labels = nil
        for s in 2...11 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(changes(), [true])
        service.checkMute(at: now.addingTimeInterval(12))
        XCTAssertEqual(changes(), [true, false])
        XCTAssertEqual(service.lastMutedSeen, now.addingTimeInterval(1))
        XCTAssertEqual(times, [now, now.addingTimeInterval(1)], "each change carries the last reading that saw muted")
        // Unknown after unmuted changes nothing.
        for s in 13...40 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(changes(), [true, false])
    }

    /// The owner muted, then selected another tab of Chrome. The recorder records the mic again after 10 s, but the
    /// app still says the owner was muted when last seen, until a sure reading says otherwise.
    func testUnreadableMuteShowsMutedWhenLastSeen() {
        let mute = FakeMute()
        let (service, changes) = meetCall(mute)
        var shown: [ShownMute] = []
        service.onShownMute = { shown.append($0) }
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now)
        XCTAssertEqual(shown, [.muted])
        mute.labels = nil
        for s in 1...11 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(changes(), [true, false], "the recorder records the mic again")
        XCTAssertEqual(shown, [.muted, .mutedWhenLastSeen])
        for s in 12...20 { service.checkMute(at: now.addingTimeInterval(Double(s))) }
        XCTAssertEqual(shown, [.muted, .mutedWhenLastSeen], "unknown changes nothing more")
        mute.labels = ["Turn off microphone"]
        // Unmuted, the state is read every 3 s: the last read was at 20.
        service.checkMute(at: now.addingTimeInterval(23))
        XCTAssertEqual(changes(), [true, false], "the tracker was already unmuted")
        XCTAssertEqual(shown, [.muted, .mutedWhenLastSeen, .none])
        service.checkMute(at: now.addingTimeInterval(26))
        XCTAssertEqual(shown.count, 3, "the same state is not sent again")
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now.addingTimeInterval(29))
        XCTAssertEqual(shown, [.muted, .mutedWhenLastSeen, .none, .muted])
        XCTAssertEqual(changes(), [true, false, true])
    }

    /// A new call starts with no mute state from the call before.
    func testEachCallStartsWithItsOwnMuteState() {
        let mute = FakeMute()
        let (service, changes) = meetCall(mute)
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now)
        mic.list = []
        service.tick(at: now.addingTimeInterval(2))
        service.tick(at: now.addingTimeInterval(4))
        service.tick(at: now.addingTimeInterval(10))
        service.checkMute(at: now.addingTimeInterval(11))
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        service.tick(at: now.addingTimeInterval(20))
        service.checkMute(at: now.addingTimeInterval(21))
        XCTAssertEqual(changes(), [true, true])
    }

    func testDuringACallTheTabsAreReadAtMostEveryTenSeconds() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        service.tick(at: now)
        tabs.queried = []
        for s in stride(from: 2.0, through: 18, by: 2) { service.tick(at: now.addingTimeInterval(s)) }
        // Ticks at 2..18 s: reads at 10 s and 20 s at the earliest, so only one in this window.
        XCTAssertEqual(tabs.queried.count, 1)
    }

    /// Without readable window titles there is no proof that the tabs are the same, so nothing is held.
    func testBeforeACallTheTabsAreReadOnEveryTickWhenTheWindowTitlesAreUnknown() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://www.youtube.com/watch?v=x", title: "YouTube", isActive: true)]
        for s in stride(from: 0.0, through: 8, by: 2) { service.tick(at: now.addingTimeInterval(s)) }
        XCTAssertEqual(tabs.queried.count, 5)
    }

    func testBrowserMicWithoutMeetingTabHasNoCandidate() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://www.youtube.com/watch?v=x", title: "YouTube")]
        XCTAssertTrue(service.snapshot(at: now).candidates.isEmpty)
    }

    func testZoomCandidateFromWindowTitles() {
        mic.list = [proc(3, "us.zoom.xos", input: true)]
        windows.titles["us.zoom.xos"] = ["Zoom Workplace", "Zoom Meeting"]
        XCTAssertEqual(service.snapshot(at: now).candidates.first?.meetingPresent, true)
        windows.titles["us.zoom.xos"] = ["Zoom Workplace"]
        XCTAssertEqual(service.snapshot(at: now).candidates.first?.meetingPresent, false)
        windows.titles["us.zoom.xos"] = nil
        XCTAssertNil(service.snapshot(at: now).candidates.first?.meetingPresent)
    }

    func testTeamsUnmatchedTitleIsUnknown() {
        mic.list = [proc(4, "com.microsoft.teams2", input: true)]
        windows.titles["com.microsoft.teams2"] = ["Chat | Microsoft Teams"]
        XCTAssertEqual(service.snapshot(at: now).candidates, [MeetingCandidate(platform: .teams, bundleID: "com.microsoft.teams2", micActive: true, meetingPresent: nil, outputActive: true)])
    }

    func testBrowserTabsNotQueriedWithoutMicOrCall() {
        mic.list = [proc(1, "com.google.Chrome", input: false), proc(5, "com.apple.Safari", input: false)]
        _ = service.snapshot(at: now)
        XCTAssertEqual(tabs.queried, [])
    }

    func testCurrentCallAppStaysCandidateWithoutMic() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertEqual(events.count, 1)
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        XCTAssertEqual(service.snapshot(at: now).candidates, [MeetingCandidate(platform: .meet, bundleID: "com.google.Chrome", micActive: false, meetingPresent: true, outputActive: true)])
    }

    func testMeetPostCallPageIsGone() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        service.tick(at: now)
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet")]
        // During a call the tabs are read again after `tabRefreshDuringCall`.
        XCTAssertEqual(service.snapshot(at: now.addingTimeInterval(DetectionService.tabRefreshDuringCall)).candidates.first?.meetingPresent, false)
    }

    func testAudioProcessIDsForCurrentCall() {
        mic.list = [proc(1, "com.google.Chrome", input: false), proc(2, "com.google.Chrome.helper", input: true), proc(3, "us.zoom.xos", input: false)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        XCTAssertEqual(service.audioProcessIDs, [])
        service.tick(at: now)
        XCTAssertEqual(service.audioProcessIDs, [1, 2])
    }

    func testReportsCallProcessesEachTick() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        var reports: [[AudioObjectID]] = []
        service.onCallProcesses = { reports.append($0) }
        service.tick(at: now)
        mic.list = [proc(2, "com.google.Chrome.helper", input: true), proc(7, "com.google.Chrome.helper", input: false)]
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(reports, [[2], [2, 7]])
    }

    func testBackgroundMeetingTabDoesNotStartACall() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [
            BrowserTab(url: "https://teams.microsoft.com/v2/", title: "Chat | Microsoft Teams", isActive: false),
            BrowserTab(url: "https://docs.google.com/document/d/1", title: "Notes", isActive: true),
        ]
        XCTAssertTrue(service.snapshot(at: now).candidates.isEmpty)
        tabs.tabs["com.google.Chrome"]![0].isActive = true
        XCTAssertEqual(service.snapshot(at: now).candidates.first?.platform, .teams)
    }

    func testBackgroundMeetingTabKeepsACallGoing() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        service.tick(at: now)
        tabs.tabs["com.google.Chrome"]![0].isActive = false
        XCTAssertEqual(service.snapshot(at: now).candidates.first?.meetingPresent, true)
    }

    func testCallAppMissingFromAudioListButRunningIsUnknown() {
        mic.list = [proc(3, "us.zoom.xos", input: true)]
        windows.titles["us.zoom.xos"] = ["Zoom Meeting"]
        windows.running = ["us.zoom.xos"]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        mic.list = []
        service.tick(at: now.addingTimeInterval(2))
        service.tick(at: now.addingTimeInterval(4))
        service.tick(at: now.addingTimeInterval(6))
        XCTAssertEqual(events.count, 1, "an audio reset must not end the call while the app runs")
        windows.running = []
        service.tick(at: now.addingTimeInterval(8))
        service.tick(at: now.addingTimeInterval(10))
        XCTAssertEqual(events.count, 2)
    }

    // MARK: Calls Mossad cannot confirm

    /// A second copy of Chrome (a test tool's) made the tab list unknown, and the owner's Meet call went unrecorded
    /// without a word. The window titles of every copy still show the Meet window, so the call starts.
    func testAnUnreadableTabListFallsBackToTheMeetWindowTitle() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.titles[chrome] = ["Meet - fkq-xdfx-vbe - Google Chrome - Sam (Work)"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now)])
    }

    func testAnUnreadableTabListWithTheMicOnWarnsAfterTenSeconds() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.titles[chrome] = ["Inbox - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var warnings: [UnconfirmedCall] = []
        service.onUnconfirmed = { warnings.append($0) }
        for i in 0...6 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings, [UnconfirmedCall(bundleID: chrome, platform: nil, reason: .cannotSeeMeeting)])
    }

    func testAMeetingTabInTheBackgroundWarns() {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: false),
                             BrowserTab(url: "https://docs.google.com/x", title: "Doc", isActive: true)]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var warnings: [UnconfirmedCall] = []
        service.onUnconfirmed = { warnings.append($0) }
        for i in 0...6 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings, [UnconfirmedCall(bundleID: chrome, platform: .meet, reason: .meetingTabNotSelected)])
    }

    /// Dictation or a voice note in a browser with no meeting tab is not a call, and says nothing.
    func testAKnownTabListWithNoMeetingDoesNotWarn() {
        let chrome = "com.google.Chrome"
        tabs.tabs[chrome] = [BrowserTab(url: "https://docs.google.com/x", title: "Doc", isActive: true)]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var warnings: [UnconfirmedCall] = []
        service.onUnconfirmed = { warnings.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings, [])
    }

    func testRecordOnTheWarningStartsTheCall() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        service.forceStartNow(bundleID: chrome, platform: .meet, at: now.addingTimeInterval(1))
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now.addingTimeInterval(1))])
        service.tick(at: now.addingTimeInterval(3))
        XCTAssertEqual(events.count, 1)
    }

    /// A call that Mossad sees but keeps off the record (the do-not-record list): Record on the notice sends its
    /// start again as the owner's choice, and the call still ends like a detected call.
    func testRecordOnABlockedCallSendsItsStartAgainAsTheOwnersChoice() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        var events: [DetectorEvent] = []
        var forced: [Bool] = []
        service.onEvent = { [unowned service] in events.append($0); forced.append(service.callIsForced) }
        service.tick(at: now)
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now)])
        service.recordBlockedCallNow(bundleID: chrome, platform: .meet, at: now.addingTimeInterval(5))
        XCTAssertEqual(events.last, .started(platform: .meet, bundleID: chrome, at: now.addingTimeInterval(5)))
        XCTAssertEqual(forced, [false, true])
        service.tick(at: now.addingTimeInterval(6))
        XCTAssertEqual(events.count, 2, "no third start")
    }

    /// The owner was muted in a call that was kept off the record, then pressed Record: the recorder starts
    /// unmuted, so the mute state must be reported again, or muted speech goes into the transcript.
    func testRecordOnABlockedCallReportsTheMuteStateAgain() {
        let mute = FakeMute()
        let (service, changes) = meetCall(mute)
        mute.labels = ["Turn on microphone"]
        service.checkMute(at: now.addingTimeInterval(1))
        XCTAssertEqual(changes(), [true])
        service.recordBlockedCallNow(bundleID: "com.google.Chrome", platform: .meet, at: now.addingTimeInterval(5))
        service.checkMute(at: now.addingTimeInterval(6))
        XCTAssertEqual(changes(), [true, true])
    }

    // MARK: Review findings

    /// Mossad was turned off during a call and on again: the detector still held the old call, so nothing recorded.
    func testAfterAResetACallThatIsStillOpenStartsAgain() {
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        service.tick(at: now.addingTimeInterval(2))
        XCTAssertEqual(events.count, 1)
        service.reset()
        XCTAssertNil(service.meetingID)
        XCTAssertEqual(service.audioProcessIDs, [])
        service.tick(at: now.addingTimeInterval(900))
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: "com.google.Chrome", at: now),
                                .started(platform: .meet, bundleID: "com.google.Chrome", at: now.addingTimeInterval(900))])
    }

    /// Teams in another language: no label ever matches, so an empty list says nothing about the call.
    func testATeamsCallWhoseControlsWereNeverSeenDoesNotEndByAnEmptyLabelList() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.running = [teams]
        mic.list = [proc(4, teams, input: true)]
        mute.labels = []
        var events: [DetectorEvent] = []
        s.onEvent = { events.append($0) }
        s.tick(at: now)
        mic.list = [proc(4, teams, input: false)]
        for i in 1...10 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1, "unknown is not gone")
    }

    /// A muted Zoom call releases the mic; the meeting window and the sound of the call keep it, also past 3 minutes,
    /// and start it when the owner joins muted.
    func testAMutedZoomCallGoesOnPastThreeMinutesAndStartsWithoutTheMic() {
        let zoom = "us.zoom.xos"
        windows.running = [zoom]
        windows.titles[zoom] = ["Zoom Workplace", "Zoom Meeting"]
        mic.list = [proc(3, zoom, input: false, output: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertEqual(events, [.started(platform: .zoom, bundleID: zoom, at: now)], "joined muted: the window and the sound are enough")
        for i in 1...150 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1)
        windows.titles[zoom] = ["Zoom Workplace"]
        service.tick(at: now.addingTimeInterval(302))
        service.tick(at: now.addingTimeInterval(304))
        XCTAssertEqual(events.count, 2)
    }

    /// A waiting room has the meeting window's title, but Zoom plays nothing and holds no mic: no recording.
    func testAZoomMeetingWindowWithNoSoundAndNoMicDoesNotStartACall() {
        let zoom = "us.zoom.xos"
        windows.running = [zoom]
        windows.titles[zoom] = ["Zoom Meeting"]
        mic.list = [proc(3, zoom, input: false, output: false)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...100 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(events.isEmpty)
    }

    /// A meeting window that stays open after the call does not record the room without an end.
    func testAZoomWindowLeftOpenEndsTheCallAfterThreeQuietMinutes() {
        let zoom = "us.zoom.xos"
        windows.running = [zoom]
        windows.titles[zoom] = ["Zoom Meeting"]
        mic.list = [proc(3, zoom, input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        mic.list = [proc(3, zoom, input: false, output: false)]
        for i in 1...89 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1)
        service.tick(at: now.addingTimeInterval(180))
        XCTAssertEqual(events.last, .ended(at: now.addingTimeInterval(180), trimTo: now))
        for i in 91...120 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 2, "the window alone starts nothing")
    }

    /// Zoom runs with no meeting and no audio: its windows are not read at all, nothing starts, and nothing warns.
    func testZoomRunningWithoutAMeetingIsQuiet() {
        final class CountingWindows: WindowTitleProbing {
            var reads = 0
            func windowTitles(bundleID: String) -> [String]? { reads += 1; return ["Zoom Workplace"] }
            func isRunning(bundleID: String) -> Bool { true }
        }
        let counting = CountingWindows()
        let s = DetectionService(mic: mic, tabs: tabs, windows: counting)
        mic.list = [proc(3, "us.zoom.xos", input: false, output: false)]
        var events: [DetectorEvent] = []
        var warnings: [UnconfirmedCall] = []
        s.onEvent = { events.append($0) }
        s.onUnconfirmed = { warnings.append($0) }
        for i in 0...10 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(events.isEmpty)
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertEqual(counting.reads, 0)
    }

    /// The owner joins a Teams app meeting muted: Teams holds no mic, but its call controls are there and the call
    /// plays. Without the mic the controls are read at most each 10 s.
    func testATeamsCallJoinedMutedStartsByItsControlsAndItsSound() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.running = [teams]
        var events: [DetectorEvent] = []
        s.onEvent = { events.append($0) }
        // A notification sound with no call: the controls are not there.
        mic.list = [proc(4, teams, input: false, output: true)]
        mute.labels = ["Chat", "Calendar"]
        for i in 0...4 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(mute.calls, 1, "one read in 10 s")
        // No sound: Teams is not asked at all.
        mic.list = [proc(4, teams, input: false, output: false)]
        mute.labels = ["Unmute mic"]
        for i in 5...12 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(mute.calls, 1)
        mic.list = [proc(4, teams, input: false, output: true)]
        s.tick(at: now.addingTimeInterval(26))
        XCTAssertEqual(events, [.started(platform: .teams, bundleID: teams, at: now.addingTimeInterval(26))])
    }

    /// During a Teams call the mute check reads the controls each few seconds; the tick uses that reading and does
    /// not walk the app again.
    func testTheTickUsesTheMuteChecksFreshReadingOfTheTeamsControls() {
        let mute = FakeMute()
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        let teams = "com.microsoft.teams2"
        windows.running = [teams]
        mic.list = [proc(4, teams, input: true)]
        mute.labels = ["Mute mic"]
        s.tick(at: now)
        s.checkMute(at: now.addingTimeInterval(1))
        mute.calls = 0
        s.tick(at: now.addingTimeInterval(2))
        s.tick(at: now.addingTimeInterval(4))
        XCTAssertEqual(mute.calls, 0)
        XCTAssertEqual(s.snapshot(at: now.addingTimeInterval(4)).candidates.first?.meetingPresent, true)
        // An old reading is not used.
        s.tick(at: now.addingTimeInterval(20))
        XCTAssertEqual(mute.calls, 1)
    }

    /// A screen share (or Zoom in another language) shows no "Zoom Meeting" window while the mic is still on.
    func testAZoomCallWithTheMicOnDoesNotEndWhenItsWindowTitleChanges() {
        let zoom = "us.zoom.xos"
        windows.running = [zoom]
        windows.titles[zoom] = ["Zoom Meeting"]
        mic.list = [proc(3, zoom, input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        windows.titles[zoom] = ["zoom share toolbar window", "zoom share statusbar window"]
        for i in 1...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1)
        // The owner left: the mic is released and no meeting window is there.
        mic.list = [proc(3, zoom, input: false)]
        service.tick(at: now.addingTimeInterval(122))
        service.tick(at: now.addingTimeInterval(124))
        XCTAssertEqual(events.count, 2)
    }

    /// Firefox holds the mic: Mossad cannot read its tabs, so it must say so and not stay silent.
    func testABrowserMossadCannotReadWarnsAndCanBeRecorded() {
        let firefox = "org.mozilla.firefox"
        mic.list = [proc(9, firefox, input: true)]
        var warnings: [UnconfirmedCall] = []
        var events: [DetectorEvent] = []
        service.onUnconfirmed = { warnings.append($0) }
        service.onEvent = { events.append($0) }
        for i in 0...6 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings, [UnconfirmedCall(bundleID: firefox, platform: nil, reason: .cannotSeeMeeting)])
        XCTAssertTrue(tabs.queried.isEmpty)
        service.forceStartNow(bundleID: firefox, platform: .meet, at: now.addingTimeInterval(14))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(service.audioProcessIDs, [9])
        // The call goes on while the mic is on, and ends by the mic alone.
        service.tick(at: now.addingTimeInterval(16))
        mic.list = [proc(9, firefox, input: false)]
        service.tick(at: now.addingTimeInterval(18))
        XCTAssertEqual(events.count, 1)
        service.tick(at: now.addingTimeInterval(50))
        XCTAssertEqual(events.count, 2)
    }

    /// Record pressed in Notification Center long after the warning: the app no longer uses the mic.
    func testRecordOnAStaleWarningDoesNothing() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.forceStartNow(bundleID: chrome, platform: .meet, at: now)
        XCTAssertTrue(events.isEmpty)
    }

    /// A hidden second copy of the browser does not answer Accessibility; the copy that answers shows the call.
    func testTheMeetTitleFallbackNeedsOnlyOneCopyToAnswer() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - fkq-xdfx-vbe - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now)])
    }

    func testDeniedAutomationIsItsOwnReason() {
        let chrome = "com.google.Chrome"
        tabs.denied = [chrome]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var warnings: [UnconfirmedCall] = []
        service.onUnconfirmed = { warnings.append($0) }
        for i in 0...6 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings, [UnconfirmedCall(bundleID: chrome, platform: nil, reason: .noAutomation)])
    }

    /// One wrong "no meeting" tab list was used for five ticks from the cache, and ended a call alone.
    func testATabListWithoutTheCallIsReadAgainOnTheNextTick() {
        let chrome = "com.google.Chrome"
        let call = [BrowserTab(url: "https://zoom.us/wc/123456789/join", title: "Zoom", isActive: true)]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = call
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        tabs.tabs[chrome] = []  // one wrong answer
        service.tick(at: now.addingTimeInterval(10))
        tabs.tabs[chrome] = call
        tabs.queried = []
        service.tick(at: now.addingTimeInterval(12))
        XCTAssertEqual(tabs.queried, [chrome])
        service.tick(at: now.addingTimeInterval(14))
        XCTAssertEqual(events.count, 1)
    }

    /// Teams web keeps the call when the owner opens Chat in the same tab, and the tab title changes: the call
    /// must not be cut in two.
    func testATeamsWebCallGoesOnWhenItsTabMovesToChat() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [BrowserTab(url: "https://teams.microsoft.com/v2/", title: "Meeting with Dana Lee | Microsoft Teams", isActive: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.tabs[chrome] = [BrowserTab(url: "https://teams.microsoft.com/v2/", title: "Chat | Microsoft Teams", isActive: true)]
        for i in 1...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        for i in 41...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events.count, 1)
    }

    /// The owner's Record on a warning is marked, so the no-record session does not stop it.
    func testAForcedCallIsMarkedAsForced() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var forced: [Bool] = []
        service.onEvent = { [unowned service] _ in forced.append(service.callIsForced) }
        service.forceStartNow(bundleID: chrome, platform: .meet, at: now)
        mic.list = []
        service.tick(at: now.addingTimeInterval(40))
        XCTAssertFalse(service.callIsForced)
        mic.list = [proc(3, "us.zoom.xos", input: true)]
        windows.titles["us.zoom.xos"] = ["Zoom Meeting"]
        service.tick(at: now.addingTimeInterval(42))
        XCTAssertEqual(forced, [true, false, false])
    }

    /// Another WebKit app records through the shared WebKit GPU process; with Safari closed that is not Safari.
    func testTheWebKitProcessWithoutSafariIsNotACall() {
        tabs.unreadable = ["com.apple.Safari"]
        mic.list = [proc(6, "com.apple.WebKit.GPU", input: true)]
        var warnings: [UnconfirmedCall] = []
        service.onUnconfirmed = { warnings.append($0) }
        for i in 0...6 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertTrue(warnings.isEmpty)
        windows.running = ["com.apple.Safari"]
        for i in 7...14 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(warnings.count, 1)
    }

    /// The recorder must know the call before its first mute change.
    func testTheMuteStateIsNotReadBeforeTheCallIsAnnounced() {
        let mute = FakeMute()
        mute.labels = ["Turn on microphone"]
        let s = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs["com.google.Chrome"] = [BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - abc-defg-hij", isActive: true)]
        let box = ChangeBox()
        s.onMuteChange = { box.changes.append($0) }
        s.onEvent = { [now] _ in s.checkMute(at: now) }
        s.tick(at: now)
        XCTAssertEqual(box.changes, [])
        s.checkMute(at: now)
        XCTAssertEqual(box.changes, [true])
    }

    // MARK: Marks during a call

    func meetTab(_ code: String, inCall: Bool = true, active: Bool = false) -> BrowserTab {
        BrowserTab(url: "https://meet.google.com/\(code)", title: inCall ? "Meet - \(code)" : "Meet", isActive: active)
    }

    func marks(_ events: [DetectorEvent]) -> [DetectorEvent] {
        events.filter { if case .marked = $0 { return true } else { return false } }
    }

    func callEvents(_ events: [DetectorEvent]) -> [DetectorEvent] {
        events.filter { if case .marked = $0 { return false } else { return true } }
    }

    /// Two Meet calls, one after the other, with the mic in use the whole time: the owner opens the next link in the
    /// call's tab. One recording with a sure mark at the first reading of the change. The call goes on, and the mute
    /// check and the service's link stay as they were: a wrong mark can never move the mute check to another page.
    func testANewLinkMarksTheCallAndDoesNotEndIt() {
        let chrome = "com.google.Chrome"
        let mute = FakeMute()
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        let change = now.addingTimeInterval(30)
        service.tick(at: change)
        XCTAssertEqual(marks(events), [], "one reading is not enough")
        tabs.queried = []
        service.tick(at: change.addingTimeInterval(2))
        XCTAssertEqual(tabs.queried, [], "one read in 4 s while a change waits")
        service.tick(at: change.addingTimeInterval(4))
        XCTAssertEqual(tabs.queried, [chrome], "the second reading is a new read, before the cache's 10 s")
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: true, at: change)])
        XCTAssertEqual(service.meetingID, "abc-defg-hij")
        service.checkMute(at: change.addingTimeInterval(5))
        XCTAssertEqual(mute.lastMeetingID, "abc-defg-hij", "the mute check keeps the call's window")
        for i in 3...60 { service.tick(at: change.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(callEvents(events), [.started(platform: .meet, bundleID: chrome, at: now)], "a mark never ends or starts a call")
        XCTAssertEqual(marks(events).count, 1)
    }

    /// The same inputs, one service whose tabs show a new link and one whose tabs keep the first link: the start and
    /// the end are the same events at the same times. The end comes by the mic, as before.
    func testAMarkNeverChangesTheStartOrTheEnd() {
        let chrome = "com.google.Chrome"
        func run(changing: Bool) -> [DetectorEvent] {
            let mic = FakeMic(), tabs = FakeTabs(), windows = FakeWindows()
            let s = DetectionService(mic: mic, tabs: tabs, windows: windows)
            var events: [DetectorEvent] = []
            s.onEvent = { events.append($0) }
            mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
            tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
            for i in 0...10 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
            if changing { tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)] }
            for i in 11...100 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
            mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
            for i in 101...110 { s.tick(at: now.addingTimeInterval(Double(i) * 2)) }
            return events
        }
        let plain = run(changing: false)
        let marked = run(changing: true)
        XCTAssertEqual(marks(marked).count, 1)
        XCTAssertEqual(callEvents(marked), plain)
        XCTAssertEqual(plain, [.started(platform: .meet, bundleID: chrome, at: now),
                               .ended(at: now.addingTimeInterval(206), trimTo: now.addingTimeInterval(200))])
    }

    /// A breakout room and the return: two marks, one call. The rule after the call reads the sequence.
    func testAChangeAndTheWayBackAreTwoMarksInOneCall() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        for i in 11...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        for i in 41...70 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        let links = marks(events).map { event -> String? in if case .marked(let link, _, _, _, _, _, _) = event { return link } else { return nil } }
        XCTAssertEqual(links, ["klm-nopq-rst", "abc-defg-hij"])
        XCTAssertEqual(callEvents(events).count, 1)
    }

    // MARK: After the owner's Stop

    private let chrome = "com.google.Chrome"

    /// A Meet call that started at `now`, ticked for 20 s, with every event and every change of `onStoppedCall`.
    private func runningCall(_ log: CallLog) -> DetectionService {
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows)
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        service.onEvent = { [unowned service] in log.events.append($0); log.links.append(service.meetingID); log.forced.append(service.callIsForced) }
        service.onStoppedCall = { log.stopped.append($0) }
        tick(service, 0...10)
        return service
    }

    private func tick(_ service: DetectionService, _ steps: ClosedRange<Int>) {
        for i in steps { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
    }

    /// The owner's Stop at a step, for the recording that started at `start`.
    private func stop(_ service: DetectionService, at step: Int, started start: Date? = nil) {
        service.ownerStoppedNow(recordingSince: start ?? now, at: now.addingTimeInterval(Double(step) * 2))
    }

    private func proc(mic on: Bool) -> [AudioProcess] { [proc(2, "com.google.Chrome.helper", input: on)] }

    private var stoppedMeet: StoppedCall { StoppedCall(bundleID: chrome, platform: .meet) }

    /// Back to back: the owner stops the first call, then opens the next link with the mic in use the whole time.
    func testAfterAStopAnotherMeetingIsANewCall() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        XCTAssertEqual(log.stopped, [stoppedMeet])
        tick(service, 11...12)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 13...20)
        XCTAssertEqual(log.events.count, 3, "\(log.events)")
        guard log.events.count == 3, case .ended(let end, nil) = log.events[1], case .started(.meet, chrome, let start) = log.events[2] else { return XCTFail() }
        XCTAssertEqual(end, start)
        XCTAssertLessThanOrEqual(start, now.addingTimeInterval(36), "nothing records meanwhile, so the tabs are read often")
        XCTAssertEqual(log.links.last, "klm-nopq-rst")
        XCTAssertEqual(log.forced.last, false, "the do-not-record gate decides about it")
        XCTAssertEqual(log.stopped, [stoppedMeet, nil])
    }

    /// The meeting that the owner stopped stays stopped, also after a visit to another one, which is kept without the
    /// seconds of the return.
    func testAfterAStopTheSameMeetingDoesNotStartAgain() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        tick(service, 11...60)
        XCTAssertEqual(log.events.count, 1)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 61...110)
        XCTAssertEqual(log.events.count, 3)
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        tick(service, 111...160)
        XCTAssertEqual(callEvents(log.events).count, 4, "\(log.events)")
        guard case .ended(let end, let trim)? = callEvents(log.events).last else { return XCTFail() }
        XCTAssertEqual(end, trim)
        XCTAssertGreaterThanOrEqual(end, now.addingTimeInterval(222))
        XCTAssertLessThanOrEqual(end, now.addingTimeInterval(232), "the first reading of the return")
        XCTAssertEqual(log.stopped, [stoppedMeet, nil, stoppedMeet])
        service.recordStoppedCallNow(at: now.addingTimeInterval(321))
        XCTAssertEqual(log.links.last, "abc-defg-hij", "the owner can still record it")
        tick(service, 161...200)
        XCTAssertEqual(callEvents(log.events).count, 6, "and then it is not stopped any more")
    }

    /// Stop is for the meeting the owner is in at that moment, also when the tabs had not shown the change yet.
    func testAStopRightAfterTheChangeIsForTheNewMeeting() {
        let log = CallLog()
        let service = runningCall(log)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        stop(service, at: 11)
        tick(service, 12...60)
        XCTAssertEqual(callEvents(log.events).count, 1)
        XCTAssertEqual(log.stopped, [stoppedMeet])
    }

    /// The next meeting's page was open already while the owner was still in the first one.
    func testAnOpenNextMeetingIsNotTheOneThatWasStopped() {
        let log = CallLog()
        let service = runningCall(log)
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true), meetTab("klm-nopq-rst")]
        stop(service, at: 10)
        tick(service, 11...20)
        XCTAssertEqual(callEvents(log.events).count, 1)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 21...30)
        XCTAssertEqual(callEvents(log.events).count, 3)
        XCTAssertEqual(log.links.last, "klm-nopq-rst")
    }

    /// The recording that the owner stopped ended by itself, and the next one began before the Stop arrived.
    func testAStopOfAnEarlierRecordingDoesNotStopTheNextOne() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10, started: now.addingTimeInterval(-60))
        XCTAssertEqual(log.stopped, [])
    }

    /// A call that started by the owner's Record was never seen as a meeting, so its absence ends nothing, also after a
    /// Stop and a new Record.
    func testRecordKeepsACallThatTheOwnerForced() {
        let log = CallLog()
        let zoom = "us.zoom.xos"
        mic.list = [proc(3, zoom, input: true)]
        windows.titles[zoom] = ["Zoom Workplace"]
        service.onEvent = { log.events.append($0) }
        service.forceStartNow(bundleID: zoom, platform: .zoom, at: now)
        tick(service, 1...5)
        stop(service, at: 5)
        service.recordStoppedCallNow(at: now.addingTimeInterval(11))
        XCTAssertEqual(log.events.count, 3)
        mic.list = [proc(3, zoom, input: false)]
        tick(service, 6...30)
        XCTAssertEqual(log.events.count, 3, "the owner is muted")
    }

    /// A change that still waits for its second reading: the link may be the old one.
    func testRecordWhileAChangeWaitsHasNoLink() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        tick(service, 11...12)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 13...14)
        service.recordStoppedCallNow(at: now.addingTimeInterval(29))
        XCTAssertEqual(log.events.count, 3)
        XCTAssertNil(log.links.last ?? nil)
    }

    func testRecordAfterAChangeOfPlatformStartsWithBoth() {
        let log = CallLog()
        let service = runningCall(log)
        tabs.tabs[chrome] = [BrowserTab(url: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_AbC%40thread.v2/0", title: "Planning", isActive: true)]
        tick(service, 11...17)
        XCTAssertEqual(marks(log.events).count, 1)
        stop(service, at: 17)
        let at = now.addingTimeInterval(35)
        service.recordStoppedCallNow(at: at)
        XCTAssertEqual(log.events.last, .started(platform: .teams, bundleID: chrome, at: at))
        XCTAssertEqual(log.links.last, "meeting_AbC")
    }

    /// Record on an older notice, after a Stop: the stop is over, so the marks go out again.
    func testRecordOnANoticeEndsTheStop() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        service.recordBlockedCallNow(bundleID: chrome, platform: .meet, at: now.addingTimeInterval(21))
        XCTAssertEqual(log.stopped, [stoppedMeet, nil])
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 11...30)
        XCTAssertEqual(marks(log.events).count, 1)
    }

    /// The case of 2026-12-16: the call changed first, then the owner pressed Stop. Only the owner can say more.
    func testAStopAfterTheChangeWaitsForTheOwnersRecord() {
        let log = CallLog()
        let service = runningCall(log)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 11...20)
        XCTAssertEqual(marks(log.events).count, 1)
        stop(service, at: 20)
        tick(service, 21...40)
        XCTAssertEqual(callEvents(log.events).count, 1)
        let at = now.addingTimeInterval(81)
        service.recordStoppedCallNow(at: at)
        XCTAssertEqual(Array(callEvents(log.events).dropFirst()), [.ended(at: at, trimTo: nil), .started(platform: .meet, bundleID: chrome, at: at)])
        XCTAssertEqual(log.links.last, "klm-nopq-rst", "the meeting the call shows now")
        XCTAssertEqual(log.forced.last, true, "the owner's Record wins over the do-not-record list")
        XCTAssertEqual(log.stopped, [stoppedMeet, nil])
        service.recordStoppedCallNow(at: at)
        tick(service, 41...50)
        XCTAssertEqual(callEvents(log.events).count, 3, "one new call")
    }

    /// Only the window title showed the change (a test browser answers for the tabs): the old link must not go into the
    /// new recording, or the two would be joined again.
    func testRecordAfterAChangeThatOnlyTheTitleShowedHasNoLink() {
        let log = CallLog()
        windows.titles[chrome] = ["Meet - Planning"]
        let service = runningCall(log)
        tick(service, 11...40)
        tabs.unreadable = [chrome]
        windows.titles[chrome] = ["Meet - Weekly check-in"]
        tick(service, 41...60)
        XCTAssertEqual(marks(log.events).count, 1)
        stop(service, at: 60)
        service.recordStoppedCallNow(at: now.addingTimeInterval(121))
        XCTAssertEqual(callEvents(log.events).count, 3)
        XCTAssertNil(log.links.last ?? nil)
    }

    func testTheEndOfTheCallEndsTheStop() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        tick(service, 11...16)
        XCTAssertEqual(log.stopped, [stoppedMeet, nil])
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tick(service, 17...20)
        XCTAssertEqual(log.events.count, 3, "joined again after leaving: a new call, as before")
    }

    /// The mic stops for a moment while the owner moves over: the new meeting is kept until it is in use again.
    func testAChangeWithTheMicOffStartsWhenTheMicIsBack() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        tick(service, 11...12)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 13...14)
        var i = 15
        mic.list = [proc(2, "com.google.Chrome.helper", input: false)]
        tick(service, i...(i + 1)); i += 2
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tick(service, i...(i + 10))
        XCTAssertEqual(callEvents(log.events).count, 3)
        XCTAssertEqual(log.links.last, "klm-nopq-rst")
    }

    private var teamsTab: BrowserTab {
        BrowserTab(url: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_AbC%40thread.v2/0", title: "Planning", isActive: true)
    }

    /// The call went on as a Teams web meeting and the owner stopped it there: no Meet tab is left, and that is no end.
    func testAStopAfterAChangeOfPlatformHolds() {
        let log = CallLog()
        let service = runningCall(log)
        tabs.tabs[chrome] = [teamsTab]
        tick(service, 11...17)
        XCTAssertEqual(marks(log.events).count, 1)
        stop(service, at: 17)
        tick(service, 18...80)
        XCTAssertEqual(callEvents(log.events).count, 1, "\(log.events)")
        XCTAssertEqual(log.stopped, [StoppedCall(bundleID: chrome, platform: .teams)])
    }

    func testAReturnToAStoppedMeetingOfAnotherPlatformHolds() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        tabs.tabs[chrome] = [teamsTab]
        tick(service, 13...50)
        XCTAssertEqual(log.events.last, .started(platform: .teams, bundleID: chrome, at: startOfLast(log.events)))
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        tick(service, 51...120)
        XCTAssertEqual(callEvents(log.events).count, 4, "\(log.events)")
        XCTAssertEqual(log.stopped, [stoppedMeet, nil, stoppedMeet])
    }

    private func startOfLast(_ events: [DetectorEvent]) -> Date {
        if case .started(_, _, let at)? = events.last { at } else { .distantPast }
    }

    /// The owner stopped A, never B: a short look back at A ends B's recording, and B records again after it.
    func testALookBackAtAStoppedMeetingDoesNotStopTheOtherOne() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        tick(service, 11...12)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 13...60)
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        tick(service, 61...75)
        XCTAssertEqual(callEvents(log.events).count, 4)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 76...100)
        XCTAssertEqual(callEvents(log.events).count, 6, "\(log.events)")
        XCTAssertEqual(log.links.last, "klm-nopq-rst")
    }

    /// The window's title changes before the tabs do: it is the same return, not a second change.
    func testRecordAfterAReturnKeepsTheLinkWithTitles() {
        let log = CallLog()
        windows.titles[chrome] = ["Meet - Planning"]
        let service = runningCall(log)
        stop(service, at: 10)
        tick(service, 11...12)
        windows.titles[chrome] = ["Meet - Weekly check-in"]
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        tick(service, 13...60)
        XCTAssertEqual(callEvents(log.events).count, 3)
        windows.titles[chrome] = ["Meet - Planning"]
        tick(service, 61...63)
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        tick(service, 64...75)
        XCTAssertEqual(callEvents(log.events).count, 4)
        XCTAssertEqual(marks(log.events), [])
        service.recordStoppedCallNow(at: now.addingTimeInterval(151))
        XCTAssertEqual(log.links.last, "abc-defg-hij")
    }

    /// A look at another meeting's page, while the tabs show the call's own link in its meeting, puts no doubt on it.
    func testRecordAfterALookAtAnotherPageKeepsTheLink() {
        let log = CallLog()
        windows.titles[chrome] = ["Meet - Planning"]
        let service = runningCall(log)
        tick(service, 11...40)
        windows.titles[chrome] = ["Meet - Weekly check-in"]
        tick(service, 41...52)
        XCTAssertEqual(marks(log.events).count, 1)
        windows.titles[chrome] = ["Meet - Planning"]
        tick(service, 53...70)
        stop(service, at: 70)
        tick(service, 71...75)
        service.recordStoppedCallNow(at: now.addingTimeInterval(151))
        XCTAssertEqual(log.links.last, "abc-defg-hij")
    }

    func testAStopOutsideACallSaysNothing() {
        let log = CallLog()
        service.onStoppedCall = { log.stopped.append($0) }
        stop(service, at: 10)
        service.recordStoppedCallNow(at: now)
        XCTAssertEqual(log.stopped, [])
    }

    func testOffForgetsTheStop() {
        let log = CallLog()
        let service = runningCall(log)
        stop(service, at: 10)
        service.reset()
        XCTAssertEqual(log.stopped, [stoppedMeet, nil])
    }

    /// The owner leaves the 1:1, its tab stays open, and the next call is in a new tab: a sure mark once the change
    /// lasted 30 s, at the time of its first reading.
    func testTheOwnTabLeftAndStillOpenMarksAfterThirtySeconds() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", inCall: false), meetTab("klm-nopq-rst", active: true)]
        for i in 15...28 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [])
        for i in 29...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: true, at: now.addingTimeInterval(30))])
        XCTAssertEqual(callEvents(events), [.started(platform: .meet, bundleID: chrome, at: now)])
    }

    /// The review's I3: the call's tab reloads (or loses its connection) for some seconds while the next meeting's
    /// waiting page is open. No mark, so nothing can cut or end the call.
    func testAReloadOfTheCallsTabWithTheNextMeetingOpenMarksNothing() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true), meetTab("klm-nopq-rst")]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", inCall: false, active: true), meetTab("klm-nopq-rst")]
        for i in 15...22 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true), meetTab("klm-nopq-rst")]
        for i in 23...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now)])
        XCTAssertEqual(service.meetingID, "abc-defg-hij")
    }

    /// The next call's tab opened early (a waiting room) while the first call goes on: no mark.
    func testBothLinksInAMeetingMarkNothing() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true), meetTab("klm-nopq-rst")]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events, [.started(platform: .meet, bundleID: chrome, at: now)])
        XCTAssertEqual(service.meetingID, "abc-defg-hij")
    }

    /// A second copy of the browser: the lists that reach it are unknown, and two sure readings inside 10 s still mark.
    func testUnknownListsBetweenTwoSureReadingsStillMark() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        service.tick(at: now.addingTimeInterval(10))
        tabs.unreadable = [chrome]
        service.tick(at: now.addingTimeInterval(12))
        XCTAssertEqual(marks(events), [])
        tabs.unreadable = []
        service.tick(at: now.addingTimeInterval(14))
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: true, at: now.addingTimeInterval(10))])
    }

    /// A call found by the window title, with no tab list: it takes its link at the first sure list with one meeting,
    /// A call found by the window title, with no tab list: it takes the link of the one meeting tab on two readings
    /// within 10 s. Its marks are not sure (the link was not read from the call's own tab at the start), and the
    /// service's link and the mute check stay as they were.
    func testACallWithNoLinkAdoptsItOnTwoReadingsAndItsMarksAreNotSure() {
        let chrome = "com.google.Chrome"
        let mute = FakeMute()
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.unreadable = []
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        for t in stride(from: 2.0, through: 18, by: 2) { service.tick(at: now.addingTimeInterval(t)) }
        XCTAssertNil(service.meetingID)
        XCTAssertEqual(marks(events), [], "taking the link is no mark")
        service.checkMute(at: now.addingTimeInterval(19))
        XCTAssertNil(mute.lastMeetingID)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        windows.answered[chrome] = ["Meet - klm-nopq-rst - Google Chrome"]
        for t in stride(from: 20.0, through: 120, by: 2) { service.tick(at: now.addingTimeInterval(t)) }
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: false, at: now.addingTimeInterval(24))])
        XCTAssertEqual(callEvents(events).count, 1)
        XCTAssertNil(service.meetingID)
    }

    /// One reading of the one meeting tab is no link: a mark from the tab after it is not made.
    func testOneReadingDoesNotGiveACallALink() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.unreadable = []
        tabs.tabs[chrome] = [meetTab("uvw-xyza-bcd", active: true)]
        service.tick(at: now.addingTimeInterval(10))
        tabs.unreadable = [chrome]
        for t in stride(from: 12.0, through: 30, by: 2) { service.tick(at: now.addingTimeInterval(t)) }
        tabs.unreadable = []
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        for t in stride(from: 32.0, through: 120, by: 2) { service.tick(at: now.addingTimeInterval(t)) }
        XCTAssertEqual(marks(events), [], "the call took its own link, so its own tab is no change")
    }

    /// The tab list is unknown and the windows show the meeting's code: on two readings within 10 s the code is the
    /// call's link from its title, sent once. It is no mark, and the service's link and the mute check stay as they were.
    func testACallWithNoLinkTakesTheCodeOfItsTitle() {
        let chrome = "com.google.Chrome"
        let mute = FakeMute()
        let service = DetectionService(mic: mic, tabs: tabs, windows: windows, mute: mute)
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        var links: [String] = []
        service.onEvent = { events.append($0) }
        service.onTitleLink = { links.append($0) }
        for i in 0...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(links, ["abc-defg-hij"])
        XCTAssertNil(service.meetingID)
        XCTAssertEqual(marks(events), [])
        service.checkMute(at: now.addingTimeInterval(121))
        XCTAssertNil(mute.lastMeetingID)
    }

    /// A meeting's name in the title is no link; a call whose own tab gave its link at the start takes none from its
    /// title; and a code that shows only after another meeting was marked is that meeting's, not the call's.
    func testATitleGivesNoLinkForANameACallWithALinkOrAfterAMark() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var links: [String] = []
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.onTitleLink = { links.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(links, [], "a name")
        windows.answered[chrome] = ["Meet - klm-nopq-rst - Google Chrome"]
        for i in 41...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events).count, 1)
        XCTAssertEqual(links, [], "the code of the meeting after a mark")

        let withLink = DetectionService(mic: mic, tabs: tabs, windows: windows)
        var linked: [String] = []
        withLink.onTitleLink = { linked.append($0) }
        tabs.unreadable = []
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        for i in 0...40 { withLink.tick(at: now.addingTimeInterval(1000 + Double(i) * 2)) }
        XCTAssertEqual(withLink.meetingID, "abc-defg-hij")
        XCTAssertEqual(linked, [], "the call's own tab gave its link")
    }

    /// The tab list is unknown (a second copy of the browser answers): the windows' Meet title changes, and a mark
    /// that is not sure, with the key of the new title, is written 10 s later, at the time of the change.
    func testATitleChangeMarksAsNotSure() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        var firstKeys: [String] = []
        service.onEvent = { events.append($0) }
        service.onFirstTitleKey = { firstKeys.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Budget review - Google Chrome"]
        for i in 41...46 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [], "a title mark waits 10 s for a sure mark of the same change")
        for i in 47...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [.marked(link: nil, platform: .meet, source: .title, sure: false, at: now.addingTimeInterval(82),
                                               titleKey: "2be7ef95b4132e1d")])
        XCTAssertEqual(firstKeys, ["08786467415118f4"])
        XCTAssertEqual(callEvents(events), [.started(platform: .meet, bundleID: chrome, at: now)])
    }

    /// The release review's I2: the next meeting's page is in front while the call's own tab is still in its meeting.
    /// The title mark says so (`ownLinkInMeeting`), from the tab list of that tick; with no tab list it says nothing.
    func testATitleMarkSaysWhetherTheOwnTabWasStillInItsMeeting() {
        let chrome = "com.google.Chrome"
        let own = BrowserTab(url: "https://meet.google.com/abc-defg-hij", title: "Meet - Weekly sync", isActive: true)
        tabs.tabs[chrome] = [own]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        var behind = own
        behind.isActive = false
        tabs.tabs[chrome] = [behind, BrowserTab(url: "https://meet.google.com/klm-nopq-rst", title: "Meet - Budget review", isActive: true)]
        windows.answered[chrome] = ["Meet - Budget review - Google Chrome"]
        for i in 41...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        let flags = marks(events).map { event -> Bool?? in
            if case .marked(_, _, .title, _, _, _, let inMeeting) = event { return .some(inMeeting) } else { return nil }
        }
        XCTAssertEqual(flags, [.some(true)])
    }

    /// The review's I5: Meet may show the code first and the meeting's name later for one call. Nothing is marked in
    /// the first 60 s; the call's first title is the one it shows at 60 s, sent once.
    func testNoTitleMarkInTheFirstMinuteAndTheFirstTitleIsTheOneAtSixtySeconds() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        var firstKeys: [String] = []
        service.onEvent = { events.append($0) }
        service.onFirstTitleKey = { firstKeys.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        for i in 11...28 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(firstKeys, [], "nothing before 60 s")
        for i in 29...100 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [])
        XCTAssertEqual(firstKeys, ["08786467415118f4"])
    }

    /// The owner looks at the next meeting's page and comes back before the mark is written: no mark.
    func testATitleChangeAndItsReturnMarkNothing() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Budget review - Google Chrome"]
        for i in 41...44 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        for i in 45...100 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [])
    }

    /// The window titles are read for the marks at most once each 4 s, and less often after a read that failed.
    func testTheTitleReadHasAPaceAndABackOff() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        service.tick(at: now)
        windows.answeredReads = 0
        for i in 1...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertLessThanOrEqual(windows.answeredReads, 30, "one read each 4 s in 120 s")
        XCTAssertGreaterThanOrEqual(windows.answeredReads, 29)
        windows.answered[chrome] = nil
        windows.answeredReads = 0
        for i in 61...120 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertLessThanOrEqual(windows.answeredReads, 5, "after each failed read the next one waits longer")
    }

    /// The owner looks at a document: the window shows no Meet title, which says nothing.
    func testAnotherTabInFrontMarksNothing() {
        let chrome = "com.google.Chrome"
        tabs.unreadable = [chrome]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Quarterly plan - Google Docs - Google Chrome"]
        for i in 41...70 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        for i in 71...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [])
    }

    /// The tabs and the title show the same change: one sure mark at the title's earlier time, no title mark.
    func testATitleChangeThatTheTabsConfirmIsOneSureMark() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        windows.answered[chrome] = ["Meet - klm-nopq-rst - Google Chrome"]
        for i in 41...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: true, at: now.addingTimeInterval(82))])
    }

    /// The owner leaves the call, its tab stays open, and the next meeting's window is in front: the title changes at
    /// once, the tabs need 30 s. The title mark waits for them, and the sure mark replaces it.
    func testATitleMarkWaitsWhileTheTabsCheckTheSameChange() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", inCall: false), meetTab("klm-nopq-rst", active: true)]
        windows.answered[chrome] = ["Meet - klm-nopq-rst - Google Chrome"]
        for i in 41...100 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [.marked(link: "klm-nopq-rst", platform: .meet, source: .tabs, sure: true, at: now.addingTimeInterval(82))])
    }

    /// The title watch reads the windows of a Meet call only.
    func testATitleOfAZoomWebCallIsNotWatched() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [BrowserTab(url: "https://us02web.zoom.us/wc/81234567890/join", title: "Zoom", isActive: true)]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        windows.answered[chrome] = ["Meet - Budget review - Google Chrome"]
        for i in 11...40 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(marks(events), [])
    }

    /// Unknown lists (a second copy of the browser answers) never make the tick read the tabs at every tick.
    func testUnknownListsDuringACallAreReadAtMostEveryTenSeconds() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        windows.answered[chrome] = ["Meet - abc-defg-hij - Google Chrome"]
        service.tick(at: now)
        tabs.unreadable = [chrome]
        tabs.queried = []
        for i in 1...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertLessThanOrEqual(tabs.queried.count, 12)
    }

    /// The fault of the rejected branch: one sure reading of a change, then only unknown lists. The change reads each
    /// 4 s while it waits, it is forgotten 10 s after its reading, and then the reads are the ones of before, each 10 s.
    func testAWaitingChangeAsksForAFewReadsOnly() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij", active: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        service.tick(at: now)
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst", active: true)]
        service.tick(at: now.addingTimeInterval(10))
        tabs.unreadable = [chrome]
        tabs.queried = []
        for i in 6...30 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        // Reads at 14 and 18 while the change waits; then 28, 38, 48, 58.
        XCTAssertEqual(tabs.queried.count, 6)
        tabs.queried = []
        for i in 31...90 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertLessThanOrEqual(tabs.queried.count, 12)
        XCTAssertEqual(marks(events), [])
    }

    /// The worst case: each normal read sees the change once and each extra read is unknown. The reads stay far
    /// below one each tick.
    func testAChangeSeenOnceAtEachReadDoesNotReadAtEachTick() {
        let scripted = ScriptedTabs { n in
            n == 0 ? [self.meetTab("abc-defg-hij", active: true)] : (n % 5 == 1 ? [self.meetTab("klm-nopq-rst", active: true)] : nil)
        }
        let service = DetectionService(mic: mic, tabs: scripted, windows: windows)
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...60 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertLessThanOrEqual(scripted.reads, 30, "at most one read in two ticks")
        XCTAssertEqual(marks(events), [])
    }

    /// A mark is never sent outside a call.
    func testNoMarkOutsideACall() {
        let chrome = "com.google.Chrome"
        mic.list = [proc(2, "com.google.Chrome.helper", input: true)]
        tabs.tabs[chrome] = [meetTab("abc-defg-hij")]
        windows.answered[chrome] = ["Meet - Weekly sync - Google Chrome"]
        var events: [DetectorEvent] = []
        service.onEvent = { events.append($0) }
        for i in 0...10 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        tabs.tabs[chrome] = [meetTab("klm-nopq-rst")]
        windows.answered[chrome] = ["Meet - Budget review - Google Chrome"]
        for i in 11...30 { service.tick(at: now.addingTimeInterval(Double(i) * 2)) }
        XCTAssertEqual(events, [])
    }
}

final class ScriptedTabs: BrowserTabProbing {
    let script: (Int) -> [BrowserTab]?
    var reads = 0
    init(_ script: @escaping (Int) -> [BrowserTab]?) { self.script = script }
    func tabs(browserBundleID: String) -> [BrowserTab]? {
        defer { reads += 1 }
        return script(reads)
    }
    func automationDenied(browserBundleID: String) -> Bool { false }
}
