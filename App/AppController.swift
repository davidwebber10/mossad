import AppKit
import AVFoundation
import Combine
import CoreAudio
import Foundation
import MossadCore
import ServiceManagement
import SwiftUI

/// Owns detection, recording, and processing, and exposes app state to the menu and the window.
@MainActor
final class AppController: ObservableObject {
    enum Status: Equatable {
        case idle
        case recording(Platform, since: Date)
    }

    enum Section: String, CaseIterable, Identifiable {
        case meetings = "Meetings", recurring = "Recurring", bookmarks = "Bookmarks", screens = "Screens", shares = "Shares",
             commitments = "Tasks",
             chat = "Chat", people = "People", analytics = "Analytics", coach = "Coach",
             settings = "Settings", log = "Log"
        var id: String { rawValue }
        /// The pages under Meetings in the sidebar, in their order there (`MeetingsPage`): Recurring first.
        static let underMeetings: [Section] = MeetingsPage.allCases.map(Section.init)

        init(_ page: MeetingsPage) {
            switch page {
            case .recurring: self = .recurring
            case .bookmarks: self = .bookmarks
            case .screens: self = .screens
            case .shares: self = .shares
            case .tasks: self = .commitments
            }
        }

        var meetingsPage: MeetingsPage? { MeetingsPage.allCases.first { Section($0) == self } }
        /// The items of the sidebar's first level.
        static var topLevel: [Section] { allCases.filter { !underMeetings.contains($0) } }
        var isUnderMeetings: Bool { Self.underMeetings.contains(self) }
        /// The key in the Go menu. Each page keeps the number it had before it moved under Meetings; Coach and Shares
        /// took the next free numbers. The pages under Meetings have theirs in `MeetingsPage.key`.
        var shortcut: KeyboardShortcut {
            if let key = meetingsPage?.key {
                return KeyboardShortcut(KeyEquivalent(key.character), modifiers: key.option ? [.command, .option] : .command)
            }
            switch self {
            case .chat: return KeyboardShortcut("3")
            case .people: return KeyboardShortcut("4")
            case .analytics: return KeyboardShortcut("5")
            case .settings: return KeyboardShortcut("6")
            case .log: return KeyboardShortcut("7")
            case .coach: return KeyboardShortcut("8")
            default: return KeyboardShortcut("1")
            }
        }
        var icon: Icon {
            switch self {
            case .meetings: .meetings
            case .commitments: .commitments
            case .chat: .sparkle
            case .people: .people
            case .analytics: .analytics
            case .coach: .coach
            case .shares: .link
            case .bookmarks: .bookmark
            case .screens: .camera
            case .recurring: .clock
            case .settings: .settings
            case .log: .log
            }
        }

        static func typeSelect(_ typed: String, from current: Section) -> Section? {
            TypeSelect.next(in: allCases.map(\.rawValue), typed: typed, after: allCases.firstIndex(of: current)).map { allCases[$0] }
        }
    }

    /// Whether a call records, for the move's look off the main actor.
    let callFlag = RecordingFlag()

    @Published private(set) var status: Status = .idle {
        // An in-person recording owns the mic until Stop; the call scan every 2 s would be thrown away.
        didSet {
            let was = if case .recording = oldValue { true } else { false }
            if was != isRecording { workers?.setRecording(isRecording) }
            callFlag.set(isRecording)
            if was, !isRecording, geminiPeopleAfterCall {
                geminiPeopleAfterCall = false
                linkGeminiPeople()
            }
            if was, !isRecording { yesAfterCall() }
            // The Now card's id, made once per change: the sidebar reads it at each of its updates.
            if case .recording(_, let since) = status {
                if nowStart?.since != since {
                    nowStart = NowCall(id: CallRecorder.callID(for: since), since: since)
                    liveChange = nil
                }
            } else {
                nowStart = nil
                liveChange = nil
            }
            let room = if case .recording(.inPerson, _) = status { true } else { false }
            detection.isSuspended = room
            // With detection suspended, the room's mic gets its own stall check.
            if room, roomMicTimer == nil {
                let recorder = recorder
                roomMicTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                    CaptureQueue.queue.async { recorder.checkMic() }
                }
            } else if !room {
                roomMicTimer?.invalidate()
                roomMicTimer = nil
            }
        }
    }
    private var roomMicTimer: Timer?
    @Published private(set) var isPaused = false
    /// What the app shows of the owner's mute in the call app (`ShownMute`). The recorder does not read it: it
    /// follows the detection's own changes.
    @Published private(set) var shownMute = ShownMute.none
    /// A preview's made-up call for the sidebar's Now card (`MOSSAD_NOW`). Nothing records, and the menu bar does
    /// not show a recording.
    @Published private(set) var previewNow: NowCall?
    /// The call that records now with the id of its start (`nowCall` prefers the live record's own id).
    private(set) var nowStart: NowCall?
    /// The sub-step each call is in while processing, such as "AssemblyAI is transcribing".
    @Published private(set) var stepDetails: [String: String] = [:]
    /// Each call's progress while it is processed, for the progress card.
    @Published private(set) var progress: [String: ProcessingProgress] = [:]
    /// The calls whose next step waits for the call that records now; each shows "Process now".
    @Published private(set) var waitingCalls: Set<String> = []
    /// What was said so far, from AssemblyAI streaming; shown while the call runs, not used for the note.
    /// What was said so far, from AssemblyAI streaming. Its own object, so only the transcript view redraws when
    /// a message arrives, not the whole window.
    let live = LiveTranscriptModel()
    @AppStorage("liveTranscript") var liveTranscriptEnabled = true
    /// Keeps frames of the meeting window while a call records. Off until the owner turns it on.
    @AppStorage(AppController.captureScreensKey) var captureScreens = false
    nonisolated static let captureScreensKey = "captureScreens"
    /// The recording backup, a `BackupChoice`: "local" (none), "server", "r2", or "s3". The bucket's secret lives in
    /// the Keychain; the rest is not secret.
    @AppStorage("storage") var storage = "local"
    /// "r2" or "s3": what the bucket fields describe, kept while the backup choice is another, so recordings that
    /// are still in the bucket can be played, moved, and deleted.
    @AppStorage("cloudBucketKind") var cloudBucketKind = ""
    @AppStorage("cloudEndpoint") var cloudEndpoint = ""
    @AppStorage("cloudBucket") var cloudBucket = ""
    @AppStorage("cloudRegion") var cloudRegion = "us-east-1"
    @AppStorage("cloudAccessKeyID") var cloudAccessKeyID = ""
    @AppStorage("cloudKeepLocalDays") var cloudKeepLocalDays = 30
    /// How long the two raw tracks of a call stay, once its recording exists.
    @AppStorage("rawTracksDays") var rawTracksDays = Retention.rawTracksDays
    /// The largest recording the server keeps, as it said in its hello. 0 for a server from before it kept any.
    @AppStorage("serverRecordingLimit") var serverRecordingLimit = 0.0
    /// The id that the server gave itself. Each recording on the server is saved with it, so a recording on
    /// another server than this one is not taken for a backup.
    @AppStorage("serverID") var serverID = ""
    /// The server a running move copies to; nil when no run is going on.
    var backupRunServerID: String?
    /// The owner asked for the move, and the server has not said yet that it keeps recordings. Until it does, the
    /// backup choice stays as it is.
    @AppStorage("backupMoveRequested") var backupMoveRequested = false
    /// Recordings that the move did not find in the bucket or on this Mac. While it is not 0, the bucket's settings
    /// are not removed by themselves.
    @AppStorage("backupMoveMissing") var backupMoveMissing = 0
    /// The owner asked for every backup to move from the bucket to the server. Stays on until the move is done,
    /// so a move that the app's end interrupted goes on at the next launch.
    @AppStorage("backupMovePending") var backupMovePending = false
    /// What the last run of the move did, in one line, and when.
    @AppStorage("backupMoveResult") var backupMoveResult = ""
    @AppStorage("backupMoveDate") var backupMoveDate = 0.0
    /// While the move copies: recordings done, of how many.
    @Published var backupMoveProgress: (done: Int, total: Int)?
    /// What the last upload pass could not do, for Settings.
    @Published var backupReport = CloudArchive.Report()
    var backupMoveRequestSeen = false
    /// Whether the server answered the last time it was asked, for the status in Settings.
    @Published var serverCheck = SettingsCheck.idle
    private var liveSessions: [LiveTranscriber] = []
    private var liveRestart: Task<Void, Never>?
    private var liveFailures = 0
    private var liveTitling: Task<Void, Never>?
    private var liveStart = Date()
    /// Where the live transcript listens in the recording's seconds, and since when this session's clock runs.
    private var liveFileOffset: TimeInterval = 0
    /// Where the live transcript did not listen in this call, for the live chat.
    var liveCoverage = LiveCoverage()
    /// Why this call has no live transcript; nil when it runs. The live chat and the quick panel say it.
    @Published var liveOff: LiveOffReason?
    /// "This call is for": the choice of the call that records now (`MoveAfterCall`); nil is `.here`.
    @Published var callChoice: (callID: String, choice: MoveAfterCall.Choice)?
    /// The carry of the owner's choice from a call to a new recording of it (`MoveAfterCall.Book`): read back at a
    /// launch, decided at each start before any send, kept again at each end.
    var carry = MoveAfterCall.Book()
    var liveOffReason: String? { liveOff?.text }
    /// The live chat of each call, so an answer that runs survives a change of tab or of view (the Chat tab and
    /// the quick panel show the same one).
    var liveChatSessions: [String: ChatSession] = [:]
    /// The quick panel's chat when no call records, kept while the app runs.
    var quickChat: ChatSession?
    /// The quick panel: a small window over any app, the global shortcut's and the menu's "Ask about this call…".
    var askPanel: AskPanelController?
    /// A moment of the live call to show in its live transcript; the live page takes it.
    @Published var liveJumpRequest: LiveJumpRequest?
    /// The owner's points on the live call's page and in the quick panel: what Mossad heard, and the call's
    /// series and people.
    let livePoints = LivePointsModel()
    /// When the open streaming sessions started, to log the time AssemblyAI bills.
    private var liveOpened: Date?
    private var liveNaming: Task<Void, Never>?
    /// The calendar around the call that records, read once when it started: the live namer matches the invite
    /// in it again with the call's times so far, as the pipeline will.
    private var liveCalendar: (callID: String, platform: Platform, meetingID: String?, start: Date, events: [CalendarEventInfo], titleKey: String?,
                               whole: Bool)?
    /// The call that records shows another meeting now: the recording goes on and is split after the call.
    @Published var liveChange: LiveMeetingChange?
    /// A call goes on and nothing records it, because the owner pressed Stop: the menu offers to record it.
    @Published var stoppedCall: StoppedCall?
    /// A code or a title key the call's window showed before its calendar read answered.
    private var liveTitleWaiting: (link: String?, key: String?) = (nil, nil)
    /// One namer for the call, across its pauses and new connections, so it does not fingerprint every voice again.
    private var liveNamer: (callID: String, namer: LiveSpeakerNamer)?
    /// One voice model for the pipeline and the live names, loaded once.
    private let embeddings = FluidEmbeddingProvider()
    /// 0 means on. Otherwise Mossad is off until this time (seconds since 1970; `.infinity` for "until I turn it on").
    /// Mac-wide: Off holds across a switch of profile.
    @AppStorage("offUntil", store: MacDefaults.store) private var offUntil: Double = 0
    private var resumeTimer: Timer?

    var isOn: Bool { offUntil == 0 }
    /// Live loudness of your mic and of the call audio, for the waveform.
    var meters: (me: LevelMeter, them: LevelMeter) { (recorder.meMeter, recorder.themMeter) }
    var offUntilDate: Date? { offUntil == 0 || offUntil == .infinity ? nil : Date(timeIntervalSince1970: offUntil) }
    @Published private(set) var meetings: [CallRecord] = [] {
        didSet {
            meetingsVersion += 1
            upcomingMemo = nil
            upcomingListMemo = nil
            if !meetingQuery.isEmpty { filterMeetings(debounce: false) }
        }
    }
    /// Opens a person from a name on a meeting page. One object for the app's life, so the pages' environment
    /// holds a reference that never changes.
    private(set) lazy var personOpener = PersonOpener { [weak self] in self?.openPerson($0) }
    /// Counts the changes of `meetings`, so a view can ask "did any meeting change" without comparing the records.
    private(set) var meetingsVersion = 0
    /// False until the first list is read at launch (off the main thread), so no view says "no meetings" meanwhile.
    @Published private(set) var meetingsLoaded = false
    @Published private(set) var processing = 0
    /// The window's title is hidden, but it names the page for the Window menu, Mission Control, and the Dock.
    @Published var section: Section = .meetings { didSet { window?.title = section.rawValue } }
    /// The page inside Coach. Its children show under Coach in the sidebar while Coach is open.
    @Published var coachPage: CoachPage = .findings
    /// The main window is in full screen, where the traffic lights leave the sidebar.
    @Published private(set) var fullScreen = false
    @Published var selectedMeetingID: String? {
        didSet { if lastMoment?.callID != selectedMeetingID { lastMoment = nil } }
    }
    @Published var namingCallID: String?
    var personToOpen: String?
    /// The one controller, for the app delegate's Dock handling.
    nonisolated(unsafe) static weak var current: AppController?
    /// Checks GitHub releases for new versions; never in an inert copy.
    private(set) lazy var updater = Updater(start: !isInert && !AppIdentity.current.isPreview,
                                            isRecording: { [weak self] in self?.isRecording ?? false },
                                            beforeInstall: { [weak self] in self?.workers?.quit() },
                                            afterNoInstall: { [weak self] in
                                                guard let self else { return }
                                                self.workers?.resume(recording: self.isRecording)
                                            })
    /// Whether the main window can be seen. A window on another desktop or behind others keeps its views
    /// alive, so animations check this and stop while it is hidden.
    @Published private(set) var windowVisible = false
    private var occlusionObserver: NSObjectProtocol?
    /// Calendar events still to come, for the Upcoming list and the menu bar.
    /// The chosen calendars' events for the next days; `upcoming` filters them against the meetings.
    @Published private(set) var calendarEvents: [CalendarEventInfo] = [] {
        didSet {
            upcomingMemo = nil
            upcomingListMemo = nil
            noRecordGate.update(events: calendarEvents)
        }
    }
    /// The upcoming meetings the owner chose not to record.
    @Published private(set) var noRecord = NoRecordBook()
    private let noRecordGate = NoRecordGate()
    /// The other profiles' do-not-record lists, read once at launch for the gate only: never shown, never logged.
    var otherNoRecord: [(id: String, name: String, book: NoRecordBook)] = []
    /// Every other live profile with its NoRecord folder; none for a copy that takes no profiles or runs on a made-up
    /// registry.
    var otherNoRecordFolders: [(id: String, name: String, folder: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AppIdentity.current.otherProfiles(in: profiles.registry).map { ($0.id, $0.name, Paths(root: $0.rootURL(home: home)).noRecord) }
    }

    /// The other profiles' lists again after the registry changed (an Add, a Rename, a Delete): a deleted profile's
    /// list leaves the gate at once, a new profile's joins it.
    func refreshOtherNoRecord() {
        otherNoRecord = otherNoRecordFolders.map { ($0.id, $0.name, NoRecordBook.peek(from: $0.folder)) }
        noRecordGate.update(book: NoRecordBook.forGate(own: noRecord, others: otherNoRecord.map(\.book)))
    }
    /// Why calls with an invite are kept off the record with no choice of the owner: an unknown list, the active
    /// profile's or another's.
    var noRecordProblem: NoRecordListProblem? { NoRecordListProblem.find(own: noRecord, others: otherNoRecord.map { ($0.name, $0.book) }) }
    /// Calls still to come, without the ones being recorded or already recorded.
    /// Views ask for this each time they draw. The list changes with the events, the meetings, and the clock, so it
    /// is computed once for each of those and for each minute.
    /// The next few, for the menu bar.
    var upcoming: [UpcomingMeeting] { Array(calendarUpcoming.prefix(UpcomingMeeting.limit)) }
    /// Every call invite in the fetched days (`UpcomingMeeting.days`), for the Meetings list, the calendar, and the
    /// prep pages.
    var calendarUpcoming: [UpcomingMeeting] { upcomingMemoNow.list }
    /// The invites of the Meetings list (the next two work days, or what the search finds in the whole read) in its
    /// day groups, with the count of the rest; made once for each minute and search, not at each draw.
    func upcomingList(query: String) -> (days: [UpcomingMeeting.Day], more: Int, after: Date) {
        let now = Date()
        let minute = Int(now.timeIntervalSince1970 / 60)
        let all = upcomingMemoNow.list
        if let memo = upcomingListMemo, memo.minute == minute, memo.query == query, memo.count == all.count { return memo.value }
        let part = UpcomingMeeting.listPart(all, query: query, now: now)
        let value = (UpcomingMeeting.byDay(part.meetings, now: now), part.more, part.after)
        upcomingListMemo = (minute, query, all.count, value)
        return value
    }
    private var upcomingListMemo: (minute: Int, query: String, count: Int, value: (days: [UpcomingMeeting.Day], more: Int, after: Date))?
    private var upcomingMemoNow: (minute: Int, list: [UpcomingMeeting]) {
        let now = Date()
        let minute = Int(now.timeIntervalSince1970 / 60)
        if let memo = upcomingMemo, memo.minute == minute { return memo }
        let list = UpcomingMeeting.from(calendarEvents, now: now, limit: .max, recorded: meetings)
        let memo = (minute, list)
        upcomingMemo = memo
        upcomingListMemo = nil
        return memo
    }
    private var upcomingMemo: (minute: Int, list: [UpcomingMeeting])?
    /// The Mac's calendars, for the choice in Settings.
    @Published private(set) var calendars: [CalendarInfo] = []
    /// The calendars Mossad reads; saved once chosen, and defaulted to the owner's own on first use.
    @Published var chosenCalendars: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "calendarIDs") ?? []) {
        didSet {
            UserDefaults.standard.set(Array(chosenCalendars), forKey: "calendarIDs")
            macCalendar.choose(chosenCalendars)
            calendar.forget()
            refreshUpcoming()
        }
    }
    private var upcomingTimer: Timer?
    /// The Meetings search text; a tag click sets it to "#Tag".
    @Published var meetingQuery = "" {
        didSet {
            guard meetingQuery != oldValue else { return }
            // A tag click, or the first text in an empty field, is not typing: the list must not show whole first.
            filterMeetings(debounce: !(meetingQuery.hasPrefix("#") || oldValue.isEmpty))
        }
    }
    /// The meetings that match `meetingQuery`; nil while it is empty, when every meeting matches. The search reads
    /// the palette's index off the main thread, a moment after the last key press.
    @Published private(set) var meetingMatches: Set<String>?
    /// Why each matching meeting matched: the place to show under its row in the list.
    @Published private(set) var meetingListMatches: [String: ListMatch] = [:]
    /// The Meetings filter: the owner's choices and what the meetings offer.
    let meetingFilter = MeetingFilterModel()
    /// The Recurring list's search and filter; it starts with the Recurring page.
    let seriesFilter = SeriesFilterModel()
    /// True once the calendar was read at least once (also when it gave nothing).
    var calendarRead = false
    /// True when the last read was whole (`CalendarRead.whole`): only then does a missing invite mean anything.
    var calendarWhole = false
    private var filterTask: Task<Void, Never>?
    private var makingRecordings = false

    func filterMeetings(debounce: Bool) {
        filterTask?.cancel()
        let query = meetingQuery
        // `#`, `@`, or punctuation alone is no search yet: every meeting stays.
        guard SearchIndex.isSearch(query) else {
            if meetingMatches != nil { meetingMatches = nil }
            if !meetingListMatches.isEmpty { meetingListMatches = [:] }
            return
        }
        let records = meetings
        filterTask = Task { [weak self] in
            if debounce { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let self else { return }
            // Until the index is first built, the plain search, without the places.
            let found = await self.search.listMatches(query)
            var ids = found.map { Set($0.keys) }
            if ids == nil {
                ids = await Task.detached(priority: .userInitiated) { MeetingSearch.matchingIDs(records, query) }.value
            }
            guard !Task.isCancelled, query == self.meetingQuery else { return }
            if self.meetingMatches != ids { self.meetingMatches = ids }
            let places = found ?? [:]
            if self.meetingListMatches != places { self.meetingListMatches = places }
        }
    }
    /// Set to open the Chat tab on a new chat.
    @Published var newChatRequest = 0
    /// The call whose live page should open on its Chat tab with the field focused; the page takes it.
    @Published var liveChatFocus: String?
    /// The summary of the older part of the call that records, for the live chat. In memory only.
    let liveSummaries = LiveSummaryCache()
    /// Live chats that get their short summary for later chats once the call ends, not on each answer.
    var liveChatsToSummarize: Set<UUID> = []
    lazy var chats = ChatStore(directory: paths.chats)
    /// A meeting to open and play from a time; the meeting view takes it when it appears.
    @Published var seekRequest: SeekRequest? {
        didSet {
            guard let s = seekRequest else { return }
            if s.mark, s.screen == nil { lastMoment = (s.callID, s.at) }
            // The tab the meeting will open on, now, so the step has it before the page turns to it.
            UserDefaults.standard.set((s.screen == nil ? MeetingDetailView.Tab.transcript : .screens).rawValue, forKey: "detailTab")
        }
    }
    /// The moment the open meeting was last opened at, for Back and Forward.
    var lastMoment: (callID: String, at: TimeInterval)?
    /// Back and Forward in the main window (`AppController+Navigation.swift`).
    let navigation = NavigationModel()
    /// A meeting asked to open that the Meetings page has not taken yet; Calendar mode opens it full-pane.
    @Published var meetingToOpen: String?

    struct SeekRequest: Equatable {
        let callID: String
        let at: TimeInterval
        /// False marks the line instead of playing from it.
        var play = true
        /// False only opens the Transcript tab, with no line marked.
        var mark = true
        /// A frame's file name: opens the Screens tab on that frame instead of the transcript.
        var screen: String?
    }
    /// When the last bookmark was made, so the controls can confirm it.
    @Published var lastBookmark: Date?
    /// The system-wide shortcuts: the bookmark's and the quick panel's.
    let hotKeys = GlobalHotKeys()
    /// The quick panel's shortcut could not be registered: Settings says so, and no key shows for it.
    @Published var askShortcutFailed = false

    let paths = Paths.live
    /// Held for the life of the app: only the copy that has it records, recovers, and processes in this folder.
    private var instanceLock: InstanceLock?
    /// With a registry file: the Mac-wide lock, so only one profile is the foreground app.
    var foregroundLock: InstanceLock?
    /// The registry as the switcher and Settings show it; read again before each change.
    @Published var profiles: ProfileRegistry.Loaded = AppIdentity.current.registry
    /// Why the last change of profiles did not happen, in words for the owner.
    @Published var profileProblem: String? { didSet { profileProblemSince = Date() } }
    /// The sheet of Settings > Profiles that is open.
    @Published var profileSheet: ProfileSheet?
    /// When `profileProblem` was set, for how long it shows.
    var profileProblemSince = Date()
    /// A switch is going on: no other change of profiles starts until it ends.
    var switching = false
    /// A preview, Rehearsal, or a second copy on the same folder: it shows the meetings and records, processes,
    /// and syncs nothing.
    private(set) var isInert = false
    /// What this process is (`RunMode`): the window app is `full` or `inert`, never a worker. Set where `isInert` is.
    /// `full` until the launch decides, as `isInert` is false until then.
    private(set) var mode: RunMode = .full
    /// The workers of the other profiles; nothing with one profile.
    private(set) var workers: WorkerManager!
    /// The switcher's second line of each other profile, from its worker's status file. A change can mean that a
    /// worker took in a meeting that this profile moved: the moves are looked at.
    @Published var workerLines: [String: String] = [:] {
        didSet { if workerLines != oldValue { checkMoves() } }
    }
    /// The look at the moves of this profile (`AppController+Moves`); nothing with one profile.
    var moveLook = MoveLook()
    /// This profile's moves that are not done, by call id, read by the look; empty with one profile.
    @Published var moves: [String: MoveOut] = [:]
    /// The share of a copy made, by call id, for a long recording.
    @Published var moveProgress: [String: Double] = [:]
    /// "Moved to Work", or the sentence of a refusal, above the list for a short time.
    @Published var moveLine: MoveShow.Line?
    /// The reasons a move left for the owner, until each line was on the screen.
    @Published var moveNotices = MoveNotices()
    /// Why a move ended that the owner has not seen yet, or that holds a call marked during its recording.
    @Published var moveEnded: [String: MoveEnded] = [:]
    /// A start after the call that was refused, with its words: the call is held, and only the owner tries again.
    @Published var moveRefused: [String: String] = [:]
    /// Why each other profile cannot take a meeting in now, as far as the app can tell.
    @Published var moveReach: [String: MoveShow.Reach] = [:]
    /// The confirmation of "Move to" that is open.
    @Published var moveRequest: MoveRequest?
    /// Set once the launch knows whether this copy is inert. Before it, and in an inert copy, the iCloud Keychain
    /// items the iPhone reads are neither written nor deleted.
    private(set) var launchDecided = false
    /// Another copy held the folder's lock at launch (+SecondCopy). The menu says so, and nothing is processed.
    @Published private(set) var isSecondCopy = false
    /// The second copy saw the lock free: the menu offers "Restart Mossad".
    @Published var otherCopyQuit = false
    @Published var restartFailed = false
    let library: VoiceLibrary
    let keychain = Keychain.app
    /// What views show from the Keychain and the coach's files, read again only when it changes (+Display).
    let keyCache = VersionedCache<APIKey, Bool>()
    let coachProfileCache = VersionedCache<Int, CoachProfile>()
    let coachReviewCache = VersionedCache<String, CoachReview?>()
    let coachPeopleCache = VersionedCache<Int, CoachPeople>()
    let coachFindingsCache = VersionedCache<String, [CoachFinding]>()
    /// The reads of how each person thinks, by person id, as of the last coach change (+Personas).
    @Published var personaReads: [String: PersonaSummary] = [:]
    /// The trait card of each call, by call id, for the deck (+Personas).
    var traitCards: [String: CoachFinding] = [:]
    /// Whether the owner shares the screen now; nil when Mossad cannot tell (+Personas).
    @Published var ownerSharing: Bool?
    /// False from an open of the quick panel when the share watch was not running, until the first read answers: the
    /// panel stays covered meanwhile (`AskPanelCover`), never shown on an old value (+Personas).
    @Published var shareReadSinceOpen = true
    /// Whether Mossad may read other apps' window titles (Screen Recording); without it a share cannot be known.
    @Published var sharePermission = true
    /// The reads that the owner opened while they are covered, by person id: one click opens a card.
    @Published var shownCovered: Set<String> = []
    var personasRunning = false
    /// A run of the steps about people was asked for while they ran: they run once more (+Personas).
    var peopleStepsAgain = false
    /// Changes of the steps' ledgers that wait for the end of a run: a step holds its ledger in memory (+Personas).
    var peopleStepsWaiting: [@Sendable () -> Void] = []
    /// The cards of all calls that wait for an answer, the newest call first (+Findings).
    @Published var findings: [CoachFinding] = []
    /// Counts the reads of the cards, so an older read never replaces a newer one.
    var findingsAsk = 0
    /// Every billed AssemblyAI and Claude request, for the costs in Analytics.
    let usage = UsageLog(directory: Paths.live.usage)
    let permissions = PermissionsMonitor()
    private let detection = DetectionService(mic: MicUsageProbe(), tabs: BrowserTabProbe(), windows: WindowTitleProbe(),
                                             mute: AccessibilityMuteProbe())
    /// The Mac's calendars (EventKit), for the choice in Settings and for every account that is not the Google one.
    private let macCalendar = EventKitCalendarSource()
    /// The owner's own Google app and its sign-in (+Google). Optional: without it, nothing changes.
    let google = GoogleSession(secrets: Keychain.app)
    let googleConnector = GoogleConnector()
    /// The directory's name for each address, from the last read (`People/google-directory.json`).
    nonisolated let googleNames = GoogleNameBook()
    /// Every 15 minutes: the Gemini notes of meetings that ended (+Google).
    var googleTimer: Timer?
    var googleRunning = false
    /// A Gemini people run is going on; one more was asked for meanwhile.
    var geminiPeopleRunning = false
    var geminiPeopleAgain = false
    /// A call held a Gemini people run back; it runs when the call ends.
    var geminiPeopleAfterCall = false
    /// The calendar the app and the pipeline read: Google for the Google calendar, the Mac for the rest.
    let calendar: MergedCalendarSource
    let notifier = Notifier()
    var pipeline: Pipeline!
    /// Used only on `CaptureQueue.queue`, except its meters, sinks, and track durations, which any thread can read.
    nonisolated let recorder: CallRecorder
    private var window: NSWindow?
    var mainWindow: NSWindow? { window }
    private var trafficLights: TrafficLights?
    /// The menu bar panel shown in a window, for a preview's screenshots.
    var panelPreviewWindow: NSWindow?
    private var housekeeping: Timer?
    private var wakeObserver: NSObjectProtocol?
    var stoppingShares = false
    private var refreshing = false
    private var refreshAgain = false
    private var outputWatcher: OutputDeviceWatcher?
    private var browserLaunchObserver: NSObjectProtocol?

    @AppStorage("deleteRecordings") var deleteRecordings = false
    @AppStorage("recordingDays") var recordingDays = 90
    @AppStorage("ownerName") var ownerName = NSFullUserName()
    @AppStorage("organization") var organization = ""
    @AppStorage("voiceFingerprints") var voiceFingerprints = true
    @AppStorage(ServiceSettings.hidesNumbersKey) var hidesNumbers = true
    @AppStorage(ServiceSettings.assemblyAIHidesKey) var assemblyAIHides = false
    /// The provider and model for each job. Keys stay in the Keychain; these names are not secret.
    @AppStorage("transcriptionProvider") var transcriptionProvider = TranscriptionProvider.assemblyai
    @AppStorage("transcriptionModel") var transcriptionModel = ""
    @AppStorage("aiProvider") var aiProvider = AIProvider.anthropic
    /// The model of each job (`ModelJob`): "" is the default of its row. `aiModel` is the Notes model.
    @AppStorage("aiModel") var aiModel = ""
    @AppStorage("aiModelCoach") var aiModelCoach = ""
    @AppStorage("aiModelPeople") var aiModelPeople = ""
    @AppStorage("aiModelChat") var aiModelChat = ""
    @AppStorage("aiModelSmall") var aiModelSmall = ""
    /// The local AI server's address, such as Ollama's http://localhost:11434/v1. Meeting text goes nowhere else.
    @AppStorage("localServerURL") var localServerURL = LocalServer.ollama.absoluteString
    /// The provider and key the "Latest" models were last read for.
    private var latestModelsSignature = ""
    /// The picked OpenRouter model's rating, from its listed prices.
    @Published var openRouterRating: Rating?
    /// Counts the local server checks, so the model menu reads the server's list again after one.
    @Published var localServerChecks = 0
    @AppStorage("mailProvider") var mailProvider = MailProvider.resend
    @AppStorage("mailDomain") var mailDomain = ""
    @AppStorage("mailEurope") var mailEurope = false
    @AppStorage("mailRegion") var mailRegion = "us-east-1"
    @AppStorage("mailAccessKeyID") var mailAccessKeyID = ""
    /// Where meetings sync: iCloud (the default), the owner's own server, or nowhere.
    @AppStorage("syncWith") var syncWith: SyncChoice = .icloud
    /// The owner's server, such as https://notes.example.com; the secret is in the Keychain.
    @AppStorage("serverAddress") var serverAddress = ""
    /// Puts the server's address and secret in iCloud Keychain, so the iPhone finds it on its own.
    @AppStorage("serverOnPhone") var serverOnPhone = true
    /// Where AI apps connect, as the server reported it.
    @AppStorage("serverMCP") var serverMCP = ""
    /// Whether the server has an AI key for the chat on share pages.
    @AppStorage("serverHasChat") var serverHasChat = false
    /// What the server's share calls can do, as it reported: 2 has the PIN, the views, and the change of an expiry.
    @AppStorage("serverShares") var serverShares = 0
    /// A link that its owner just stopped and may still bring back; the Shares page shows Undo meanwhile.
    @Published var stoppedShare: MeetingLink?
    @AppStorage("shareAIKey") var shareAIKey = true
    var syncRunning = false
    /// The server learns the owner's name and time zone once a launch, for the MCP's answers and dates.
    var serverConfigSent = false
    var syncAgain = false
    /// The sync engine for the chosen store, rebuilt when the choice or the server changes.
    var syncEngine: (key: String, sync: CloudSync)?
    /// With iCloud sync and a server set up, the server keeps a copy of the meetings for ChatGPT.
    var mirrorEngine: (key: String, sync: CloudSync)?
    @Published var syncActivity = SyncActivity()
    @Published var shareBook = ShareBook()
    /// The meeting the Share sheet is open for.
    @Published var sharingCallID: String?
    /// The meeting whose "Transcribe again" sheet is open.
    @Published var transcribingAgainCallID: String?
    @AppStorage("coachEnabled") var coachEnabled = false
    /// "Send anonymous usage statistics" (Settings › Storage & Sync): on by default (+UsageStats).
    @AppStorage(UsageReportPlan.enabledKey, store: MacDefaults.store) var usageStatsEnabled = true
    /// The wait, the daily check, and the send; cancelled when the owner turns the statistics off.
    var usageStatsTask: Task<Void, Never>?
    /// The days the app ran and the failures by kind, for the statistics only.
    let usageCounters = UsageCounterStore(directory: Paths.live.usage)
    /// Calls that start before this (seconds since 1970) are not coached, so turning the coach on does not review years of calls.
    @AppStorage("coachSince") var coachSince: Double = 0
    /// The coach's reads of how each person thinks (Settings > Coach). On with the coach.
    @AppStorage("personaEnabled") var personaEnabled = true
    /// The reads in the `people` tool of other AI apps (`Mossad --mcp`): on, by the owner's choice.
    @AppStorage("personaInMCP") var personaInMCP = true
    /// The in-app step reads calls from this time on (seconds since 1970); older calls are the first fill's.
    @AppStorage("personaSince") var personaSince: Double = 0
    /// One line for Settings > Coach when older calls wait for the owner (`PersonaBudget`). No notification.
    @Published var personaFillNote: String?
    /// What that row offers: its button holds it, and the yes is for that and no more (`YesOffer.approves`).
    @Published var personaFillOffer: YesOffer?
    /// "Remember small talk" (Settings > Coach): on until the owner turns it off.
    @AppStorage(ServiceSettings.rememberSmallTalkKey) var rememberSmallTalk = true
    /// The first round of the reads waits for the owner (`PersonReadBacklog`): the row of Settings > Coach.
    @Published var personReadWait: PersonReadBacklog.Wait?
    /// What that row offers: its button holds it, and the yes is for that and no more (`YesOffer.approves`).
    @Published var personReadOffer: YesOffer?
    /// A yes to one of the two rows that the owner gave while a call records: checked and saved when the call ends
    /// (`YesAfterCall`, `yesAfterCall()`). The row says "After this call." meanwhile.
    @Published var personReadYes = YesAfterCall()
    @Published var personaFillYes = YesAfterCall()
    /// How far the first round of the reads is while it runs: the same row then says so in place of the question.
    @Published var personReadProgress: PersonReadBacklog.Progress?
    /// The references step of this launch is done: the records have their people's ids. The reads wait for it.
    var peopleReferencesReady = false
    /// The reads were made one time since launch: before that, an empty list is not "nobody".
    var personaReadsMade = false
    var coverWasRecording = false
    /// Whether the share watch runs in this copy, and how many pages of a person show: a person's page has its
    /// phrases to cover during a share, also with the reads off.
    var shareWatchOn = false
    var personPagesShown = 0
    @AppStorage("commitmentsSince") var commitmentsSince: Double = 0
    @AppStorage("coachEmailEnabled") var coachEmailEnabled = false
    @AppStorage("coachMonthlyEmail") var coachMonthlyEmail = false
    @AppStorage("coachLastMonthEmail") var coachLastMonthEmail: Double = 0
    @AppStorage("coachEmailTo") var coachEmailTo = ""
    @AppStorage("coachEmailFrom") var coachEmailFrom = ""
    @AppStorage("coachLastEmail") var coachLastEmail: Double = 0
    @Published var coaching = false
    /// Bumped after each review so open Coach tabs reload from disk.
    @Published var coachVersion = 0 { didSet { refreshFindings() } }
    /// Raised when a "Latest" model or the provider's list changed, so a row that names a model reads it again.
    @Published var modelsVersion = 0
    /// The models that the rows of the older calls and of the reads (Settings > Coach) were last priced for.
    var peopleRowsModels: (habits: String, people: String)?
    /// The estimate of the reads after a change of the People model: one at a time (`peopleModelsChanged`).
    var peopleEstimate: Task<Void, Never>?
    /// Bumped when chats change on another device, so the Chat list reloads.
    @Published var chatsVersion = 0
    @Published var commitmentsVersion = 0
    /// Whether the lists kept in files have rows, for the export offers (`AppController+Export.swift`).
    @Published var exportLists = ExportLists()
    /// From the click on an Export item until its file is written or the export ends: the items wait meanwhile.
    @Published var exporting = false
    /// The shares as the Shares page last read them from the server, for the Shares CSV; nil before any answer.
    @Published var sharesRemote: [ServerShare]?
    /// The people references of the window's place, made again only when the people store changes.
    let navigationPeopleCache = VersionedCache<ObjectIdentifier, PersonReferences>()
    /// The recurring meetings and the owner's points for next time (`AppController+Series.swift`).
    let series = SeriesModel()
    var findingCommitments = false
    private var iCloudTimer: Timer?
    /// The search palette (Command-K) and its index, kept up to date as meetings, tasks, and chats change.
    let search = SearchModel()
    var searchObservers: [AnyCancellable] = []
    /// The list searches on screen (`ListSearchToggle`), so Command-F knows whether the page has one.
    var listSearches = 0
    /// Bumped by Command-F on a page with a list search: its field comes down and takes the focus.
    @Published var findRequest = 0
    /// Bumped by Return or Down Arrow in a list's search field, and when it closes: the list takes the focus.
    @Published var listFocusRequest = 0
    /// Bumped by `openPerson`, so a People page already open selects the person too.
    @Published var personRequests = 0
    /// A task or a chat to select when its page shows; the page clears it.
    @Published var taskToOpen: UUID?
    /// The chat's cards and receipts with a click in work: a second click on one does nothing.
    @Published var actionsInWork: Set<UUID> = []
    @Published var chatToOpen: UUID?

    /// The mic is recorded raw: when Chrome also uses voice processing, macOS gives a second voice-processing
    /// client silence. Echo from the speakers is dropped later by TranscriptMerger.
    /// The recorder calls these closures on the capture queue. Built outside the main actor so Swift does not
    /// tie them to the main thread and stop the app when they run there.
    nonisolated private static func makeRecorder(paths: Paths) -> CallRecorder {
        CallRecorder(paths: paths, makeThem: { ProcessTap(processObjectIDs: $0) }, makeMe: { MicCapture(voiceProcessing: false) },
                     systemAudioAllowed: { TCC.preflight("kTCCServiceAudioCapture").map { $0 == 0 } ?? true },
                     // Not asked yet is not a refusal: only a known "no" is told to the owner.
                     micAllowed: { ![.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) },
                     makeScreens: Self.makeScreens)
    }

    /// The shared-screen capture for one call: only with the setting on and the permission given. The check shows
    /// no prompt, so a call never asks for anything.
    nonisolated private static func makeScreens(_ call: ScreenCall) -> ScreenCapturing? {
        guard !Rehearsal.isOn, UserDefaults.standard.bool(forKey: captureScreensKey) else { return nil }
        guard CGPreflightScreenCaptureAccess() else {
            Log.info("Shared screens are not captured: Screen & System Audio Recording is not allowed")
            return nil
        }
        let probe = PresenterProbe()
        let source = WindowFrameSource(platform: call.platform, bundleID: call.bundleID, meetingID: call.meetingID)
        // Turned off in a call, the capture ends at once; the name is read from the window that is captured.
        return ScreenRecorder(dir: call.directory, source: source, offset: call.offset,
                              isEnabled: { UserDefaults.standard.bool(forKey: captureScreensKey) },
                              presenter: { [weak source] in probe.presenter(bundleID: call.bundleID, windowTitle: source?.windowTitle) })
    }

    init() {
        // A worker never makes the window app's objects (`WorkerEntry`).
        precondition(!WorkerLaunch.isWorker(CommandLine.arguments))
        try? paths.ensureDirectories()
        Log.directory = paths.logs
        // A preview only looks: its lines would fill the owner's log with starts that recorded nothing.
        Log.writesFile = !CommandLine.arguments.contains("--ui-preview")
        library = VoiceLibrary(directory: paths.voices)
        recorder = Self.makeRecorder(paths: paths)
        // A preview never reads Google: it shows the folder it was given and asks no service.
        let names = googleNames
        let googleCalendar = GoogleCalendarSource(session: google, names: { names.value })
        let googleAllowed = !CommandLine.arguments.contains("--ui-preview")
        calendar = MergedCalendarSource(mac: macCalendar, google: { googleAllowed ? googleCalendar : nil })
        Self.current = self
        // Before the sync choice existed, turning iCloud sync off was its own switch.
        if UserDefaults.standard.object(forKey: "syncWith") == nil, UserDefaults.standard.object(forKey: "iCloudSync") as? Bool == false {
            syncWith = .off
        }
        shareBook = ShareBook.load(from: paths.shares)
        rememberBucketKind()
        noRecord = NoRecordBook.load(from: paths.noRecord)
        // Not recording is Mac-wide: another profile's refusal blocks here too, and its blocked call goes on.
        let otherFolders = otherNoRecordFolders
        otherNoRecord = otherFolders.map { ($0.id, $0.name, NoRecordBook.peek(from: $0.folder)) }
        noRecordGate.update(book: NoRecordBook.forGate(own: noRecord, others: otherNoRecord.map(\.book)))
        noRecordGate.persistSession(in: paths.noRecord)
        noRecordGate.adopt(sessionsIn: otherFolders.map(\.folder))
        // The chosen calendars apply before anything matches a call to an invite.
        macCalendar.choose(UserDefaults.standard.stringArray(forKey: "calendarIDs").map(Set.init))
        loadGoogleNames()
        // A part the owner turned off is not read, whatever the sign-in gave.
        google.choose(googleConnector.scopes)
        rebuildPipeline()
        observeForSearch()
        // The Google step's state is drawn by views that watch the controller.
        searchObservers.append(googleConnector.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        meetingFilter.attach(self)
        navigation.attach(self)

        // Development hook: `--ui-preview` opens the UI on $MOSSAD_ROOT with no detection, recording, or
        // processing, so the screens can be checked while the installed copy records a call.
        let preview = CommandLine.arguments.contains("--ui-preview")
        // Rehearsal only walks through setup: like a preview, it starts no detection, recording, processing, or sync.
        // A second copy on the same folder would delete or cut the first copy's live recording at launch.
        if !preview, !Rehearsal.isOn {
            // With profiles, one copy of Mossad is the foreground app for the Mac: the Mac-wide lock first, then the
            // folder's. `LaunchLocks` decides what this copy keeps; a second copy keeps no lock.
            var macWide: LaunchLocks.Result?
            if ProfileLaunch.takesForegroundLock(AppIdentity.current) {
                switch InstanceLock.acquire(root: Self.macWideLockFolder) {
                case .held(let lock): foregroundLock = lock; macWide = .held
                case .taken: macWide = .taken
                case .failed(let code):
                    macWide = .failed
                    Log.error("Could not take the Mac-wide lock: \(String(cString: strerror(code)))")
                }
            }
            var folder: LaunchLocks.Result?
            if LaunchLocks.triesFolder(macWide: macWide) {
                switch InstanceLock.acquire(root: paths.root) {
                case .held(let lock): instanceLock = lock; folder = .held
                case .taken: folder = .taken
                case .failed(let code):
                    folder = .failed
                    // Not a sign of another copy, so this copy works as before the lock existed.
                    Log.error("Could not lock \(paths.root.path): \(String(cString: strerror(code)))")
                }
            }
            let decision = LaunchLocks.decide(macWide: macWide, folder: folder)
            Log.info("Profiles: this copy is \(AppIdentity.current.profile.id)\(AppIdentity.current.madeUpRegistry ? " at \(paths.root.path)" : ""); "
                     + "Mac-wide lock \(macWide.map { "\($0)" } ?? "not used"), folder lock \(folder.map { "\($0)" } ?? "not tried"), second copy \(decision.secondCopy)")
            if !decision.keepsMacWide { foregroundLock = nil }
            if decision.secondCopy {
                isSecondCopy = true
                Log.error(macWide == .taken ? "Another copy of Mossad runs on this Mac; this copy only shows the meetings"
                                            : "Another copy of Mossad uses \(paths.root.path); this copy only shows the meetings")
                notifier.postSecondCopy(otherQuit: false)
                waitForInstanceLock()
            }
        }
        let inert = RunMode.decide(preview: preview || AppIdentity.current.isPreview, rehearsal: Rehearsal.isOn, secondCopy: isSecondCopy,
                                   madeUpRegistry: AppIdentity.current.madeUpRegistry) == .inert
        // The detection, the recording, the hot keys, the login item, the updater, the permissions, the notifications,
        // the usage statistics, and the upkeep run only in a `full` copy; an `inert` one only shows.
        mode = inert ? .inert : .full
        isInert = inert
        workers = WorkerManager(identity: .current, mode: mode, proof: DevHooks.proofWorkers) { [weak self] in self?.workerLines = $0 }
        launchDecided = true
        if inert {
            Log.info("iCloud Keychain: this copy is inert and leaves the items for the iPhone alone")
        } else {
            updateSharedAIKey()
            updateSharedServer()
            noteSync()
        }
        // Reading the calendar records nothing. A preview lists made-up calendars, and its invites come from MOSSAD_UPCOMING.
        if inert { refreshUpcoming() }
        if !inert {
            startPeople()
            enableLaunchAtLoginOnce()
            notifier.onOpen = { [weak self] callID in self?.openNaming(callID) }
            notifier.onRecord = { [weak self] bundleID, platform in
                self?.afterLaunch {
                    guard let self, case .idle = self.status else { return }
                    self.detection.forceStart(bundleID: bundleID, platform: platform)
                }
            }
            notifier.onRecordBlocked = { [weak self] bundleID, platform in
                self?.afterLaunch {
                    guard let self, case .idle = self.status else { return }
                    self.detection.recordBlockedCall(bundleID: bundleID, platform: platform)
                }
            }
            notifier.onNotACall = { [weak self] call in self?.quietUnconfirmed(call) }
            for answer in UnconfirmedDismissals(data: MacDefaults.store.data(forKey: "notACall")).active(at: Date()) {
                detection.dismissUnconfirmed(answer.call, until: answer.until)
            }

            let detection = detection
            let recorder = recorder
            detection.onEvent = { @Sendable [weak self] event in
                // Read the call's audio processes on the detection queue, where they were just computed.
                let ids = detection.audioProcessIDs
                let meetingID = detection.meetingID
                let forced = detection.callIsForced
                // A mark goes into the recording and nowhere else (`reachesTheGate` is false): it never ends a recording,
                // never starts one, and never asks the do-not-record gate.
                if case .marked(let link, let platform, let source, let sure, let at, let titleKey, let ownLinkInMeeting) = event {
                    CaptureQueue.queue.async {
                        recorder.addCallMark(link: link, platform: platform, source: source, sure: sure, at: at, titleKey: titleKey,
                                             ownLinkInMeeting: ownLinkInMeeting)
                    }
                    Task { @MainActor in self?.showChange(link: link, platform: platform, sure: sure, at: at, callLink: meetingID) }
                    return
                }
                guard let self else { return }
                // Before anything records or streams: a meeting the owner marked stays off the record, for the whole
                // call session (a late end, a mic gap, Off then On, a restart); the owner's Record wins. At launch the calendar comes a moment
                // after detection, so the first call waits for it.
                switch event {
                case .started(let platform, let bundleID, let at):
                    self.noRecordGate.waitForCalendar(timeout: 3)
                    if self.noRecordGate.blocksStart(platform: platform, bundleID: bundleID, meetingID: meetingID, at: at, forced: forced) {
                        if let block = self.noRecordGate.currentBlock, block.listUnreadable {
                            // Not the owner's choice, so never silent: say it at each call, with a way to record.
                            Log.error("Not recording \(block.title): the do-not-record list could not be read")
                            Task { @MainActor in
                                self.notifier.postNotRecorded(title: block.title, bundleID: bundleID, platform: platform,
                                                              problem: self.noRecordProblem ?? .own)
                            }
                        } else {
                            Log.info("Not recording \(platform.displayName): the owner chose not to record this meeting")
                        }
                        return
                    }
                case .ended(let at, _):
                    if self.noRecordGate.callEnded(at: at) { return }
                case .marked:
                    return
                }
                // Recorder commands go straight from the detection queue to the capture queue, so they keep
                // the detector's order relative to the process updates below. The UI follows on the main actor.
                CaptureQueue.queue.async { self.capture(event, processIDs: ids, meetingID: meetingID, recorder: recorder) }
                Task { @MainActor in self.show(event, meetingID: meetingID) }
            }
            detection.onStoppedCall = { @Sendable [weak self] call in
                Task { @MainActor in self?.stoppedCall = call }
            }
            detection.onUnconfirmed = { @Sendable [weak self] call in
                Task { @MainActor in
                    self?.countUsage(.detect)
                    guard let self, case .idle = self.status else { return }
                    self.notifier.postUnconfirmed(call)
                    // A missing permission is said one time a day, not on each use of the mic.
                    if call.reason == .noAutomation { self.quietUnconfirmed(call) }
                }
            }
            detection.onFirstTitleKey = { @Sendable [weak self] key in
                CaptureQueue.queue.async { recorder.setFirstTitleKey(key) }
                Task { @MainActor in self?.liveTitleSeen(link: nil, key: key) }
            }
            // The code of the call's own Meet title, when its tab gave no link: the calendar match reads it, nothing else.
            detection.onTitleLink = { @Sendable [weak self] code in
                CaptureQueue.queue.async { recorder.setTitleLink(code) }
                Task { @MainActor in self?.liveTitleSeen(link: code, key: nil) }
            }
            // The recorder ends a mute span where "muted" was last seen, not where the unmute was seen.
            detection.onMuteChangeAt = { @Sendable [weak self] muted, lastMutedSeen in
                if self?.noRecordGate.isBlockingCall == true { return }
                CaptureQueue.queue.async { recorder.setMuted(muted, lastSeenMuted: lastMutedSeen) }
            }
            detection.onShownMute = { @Sendable [weak self] shown in
                // A call that stays off the record has no recorder and no menu state to follow.
                if self?.noRecordGate.isBlockingCall == true { return }
                Task { @MainActor in
                    // A change that arrives after the end of its call must not leave the menu on "muted".
                    guard let self, self.isRecording else { return }
                    self.shownMute = shown
                }
            }
            // A recording that loses one side of the call (no permission, a full disk, a dead source) says so once.
            let notifier = notifier
            CaptureQueue.queue.async {
                recorder.onProblem = { [weak self] problem, _ in
                    notifier.postCaptureProblem(problem)
                    Task { @MainActor in self?.countUsage(.detect) }
                }
            }
            detection.onCallProcesses = { @Sendable [weak self] ids in
                self?.noRecordGate.seen(at: Date())
                CaptureQueue.queue.async { recorder.updateThemProcesses(ids) }
            }
            // Detection starts in `finishLaunch`, after the interrupted calls are recovered.
            let isRecordingNow: @Sendable () async -> Bool = { [weak self] in await self?.isRecording ?? false }
            HeavyWorkGate.shared.setCheck(isRecordingNow)
            // The set is read again on the main actor: two changes from two threads can arrive out of order.
            HeavyWorkGate.shared.onWaitingChange { [weak self] _ in
                Task { @MainActor in self?.waitingCalls = HeavyWorkGate.shared.waiting }
            }
            outputWatcher = OutputDeviceWatcher { @Sendable in
                CaptureQueue.queue.async { recorder.rebuildThem() }
            }
            requestPermissions()
            _ = updater
            // Tried again for a while: after a switch the instance before may still hold them for a moment.
            hotKeys.onRegistered = { [weak self] id in if id == .ask { self?.askShortcutFailed = false } }
            hotKeys.register(.bookmark, HotKeyShortcut.bookmark, retrying: true) { [weak self] in self?.bookmarkCurrentCall() }
            registerAskShortcut(retrying: true)

            refreshUpcoming()
            // Chats and notes from the phone arrive within five minutes.
            iCloudTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                // Not while recording: the call itself syncs once it is written, and the recording gets the disk and network.
                Task { @MainActor in if self?.isRecording == false { self?.syncNow() } }
            }
            upcomingTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshUpcoming() }
            }
            // The Gemini notes of meetings that ended: a light read every 15 minutes, never while a call records.
            googleTimer = Timer.scheduledTimer(withTimeInterval: GeminiImport.checkEvery, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.runGeminiCheck() }
            }
            housekeeping = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task(priority: .utility) { await self?.runHousekeeping() }
                Task { @MainActor in self?.refreshLatestModels() }
            }
            // A call that failed while the Mac went to sleep (no network) tries again at wake, not up to an hour later.
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(20))
                    self?.processPending()
                }
            }
        }
        // The recovery and the first list decode every record: off the main thread, so the menu bar icon and the
        // window do not wait for them. The order stays: recover, then start detection, then process.
        let paths = paths, recovers = mode.does(.recover)
        Task.detached(priority: .userInitiated) { [weak self] in
            // Before detection starts: a call that starts during a slow launch must not look like a crashed one.
            let (held, recovered) = recovers ? ProcessingQueue(paths: paths).recoverInterruptedCalls() : ([], [])
            let records = Self.previewFailures(MeetingIndex(paths: paths).all())
            await self?.finishLaunch(records, held: held, recovered: Set(recovered), inert: inert)
        }
        Log.info("Mossad started")
        // The launch used to block when a record could not be read from a volume that does not answer, and that was
        // visible. Now the app shows, so say when detection could not start.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if let self, !self.meetingsLoaded { Log.error("The meetings are still not read 30 s after launch; calls are not detected until they are") }
        }
        // Started now, so it knows about Low Data Mode before the first call.
        _ = NetworkPath.shared
    }

    /// The rest of the launch, once the records are read: everything that needs the meeting list or the recovery.
    /// Recordings that the owner asked for before the recovery at launch was done; they start after it.
    private var waitingForLaunch: [() -> Void] = []

    private func afterLaunch(_ work: @escaping () -> Void) {
        if meetingsLoaded { work() } else { waitingForLaunch.append(work) }
    }

    private func finishLaunch(_ records: [CallRecord], held: [String], recovered: Set<String>, inert: Bool) {
        meetings = records
        meetingsLoaded = true
        reportMacWideStrays()
        // The count of the cards in the sidebar, from the start, and again as cards get old.
        refreshFindings()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1800))
                self?.refreshFindings()
            }
        }
        defer {
            let waiting = waitingForLaunch
            waitingForLaunch = []
            waiting.forEach { $0() }
        }
        if !inert {
            // A delete of a profile that stopped goes on.
            finishRemovals()
            // A move of this profile goes on, and a meeting moved here is taken in: with two profiles or more only.
            checkMoves()
            startMoveLook()
            // A call marked for another profile that a quit or a crash ended: a new recording of it keeps the choice.
            carry.launched(records, recovered: recovered, now: Date())
            // A recovered call whose muted parts are still in its track is held back; the pipeline tries again.
            if !held.isEmpty { notifier.postCaptureProblem(.mutedNotSilenced) }
            if isOn || (offUntilDate.map { $0 <= Date() } ?? false) {
                offUntil = 0
                detection.start()
            } else {
                scheduleTurnOn()
            }
            Task(priority: .utility) { await runHousekeeping() }
            relinkEmails()
            Task(priority: .utility) { await track { await self.pipeline.continueSplitMeetings() } }
            announceSetAsideFiles()
            backfillSummaries()
            backfillTitlesAndDecisionTimes()
            // The coach's reads on people: a minute after launch, so a call being processed goes first.
            Task {
                try? await Task.sleep(for: .seconds(60))
                await runPeopleSteps()
                await writeOwnerRead()
            }
            startShareWatch()
            startUsageStats()
        }
        // The other profiles' workers, once this launch is done: none with one profile. On a made-up registry only
        // with the proof hook.
        workers.start(recording: isRecording)
        DevHooks.run(self, inert: inert)
    }

    // MARK: State

    /// The calendar title of the call being recorded, when it is known already.
    var recordingTitle: String? { meetings.first { $0.status == .recording && $0.titleSource != .platform }?.title }

    /// The step of the oldest call in progress, for the panel and the sidebar.
    var currentStep: ProcessingStep? {
        meetings.filter { ProcessingStep(status: $0.status) != nil }.min { $0.start < $1.start }.flatMap { ProcessingStep(status: $0.status) }
    }

    var isRecording: Bool {
        if case .recording = status { return true }
        return false
    }

    /// Whether `r` is the call being recorded now: its record says so and it began when the recording did. A saved
    /// copy that still says "recording" after the call stopped is not live.
    func isLive(_ r: CallRecord) -> Bool {
        if case .recording(_, let since) = status { return r.isLive(recordingSince: since) }
        return false
    }

    var callsNeedingNames: [CallRecord] {
        meetings.filter { $0.status == .written && !$0.unknownSpeakers.isEmpty }
    }

    /// Reads the meeting list off the main thread. Only records whose file changed are decoded again (see
    /// `RecordCache`), and a refresh asked for during one runs once more after it, so the list ends up current.
    func refresh() {
        if refreshing { refreshAgain = true; return }
        refreshing = true
        let paths = paths
        Task.detached(priority: .userInitiated) { [weak self] in
            let records = Self.previewFailures(MeetingIndex(paths: paths).all())
            await MainActor.run {
                guard let self else { return }
                // Only a changed list is assigned: each assignment draws every view that reads the controller again.
                if records != self.meetings { self.meetings = records }
                // A page of a recording that was cut shows its first part, as a merge shows the joined meeting.
                if let shown = self.selectedMeetingID, !records.contains(where: { $0.id == shown }),
                   let part = CutRecord.firstPart(of: shown, in: records) { self.selectedMeetingID = part }
                self.refreshing = false
                if self.refreshAgain {
                    self.refreshAgain = false
                    self.refresh()
                }
            }
        }
    }

    /// Development hook, in a preview only: `MOSSAD_ERROR_PREVIEW=sync,chat,meetingChat,coach,org,processing,failed`
    /// shows those error cards with sample errors, so each one can be captured without breaking anything.
    static func errorPreview(_ surface: String) -> FriendlyError? {
        guard CommandLine.arguments.contains("--ui-preview"),
              let list = ProcessInfo.processInfo.environment["MOSSAD_ERROR_PREVIEW"]?.split(separator: ","),
              list.contains(Substring(surface)) else { return nil }
        return ErrorPreview.sample(surface == "meetingChat" ? "chat" : surface)
    }

    /// `processing` puts the newest meeting back in its summary step after two busy replies; `failed` marks it
    /// failed with a raw gateway page as its reason. Only in memory.
    nonisolated private static func previewFailures(_ records: [CallRecord]) -> [CallRecord] {
        guard CommandLine.arguments.contains("--ui-preview"),
              let list = ProcessInfo.processInfo.environment["MOSSAD_ERROR_PREVIEW"]?.split(separator: ","),
              let i = records.indices.filter({ records[$0].status == .written }).max(by: { records[$0].start < records[$1].start })
        else { return records }
        var records = records
        if list.contains("processing") {
            records[i].status = .identified
            records[i].attempts = 2
            records[i].failureReason = "Anthropic error 529"
            records[i].nextAttempt = Date().addingTimeInterval(240)
        } else if list.contains("failed") {
            records[i].status = .failed
            records[i].failedStep = .recorded
            records[i].attempts = 3
            records[i].failureReason = "AssemblyAI HTTP 502: <html><head><title>502 Bad Gateway</title></head><body><center><h1>502 Bad Gateway</h1></center></body></html>"
        }
        return records
    }

    /// Cached, because views ask while they draw; `keysChanged()` after each Keychain write.
    func hasKey(_ key: APIKey) -> Bool { keyCache.value(key, version: 0) { keychain.get(key) != nil } }

    /// Reads the provider's model list off the main thread when the provider or key changed, or once a day, so the
    /// "Latest" choices follow new models. A changed model rebuilds the pipeline.
    func refreshLatestModels() {
        let provider = aiProvider, key = provider.key.flatMap { keychain.get($0) }
        let signature = "\(provider.rawValue)-\(key?.hashValue ?? 0)"
        guard !LatestModel.aliases(for: provider).isEmpty, key != nil,
              signature != latestModelsSignature || LatestModelCache.shared.needsRefresh(provider) else { return }
        latestModelsSignature = signature
        // Only the pipeline keeps a model it made: every other job makes its model at each use.
        let notes = services.model(for: .notes)
        Task.detached { [weak self] in
            guard await LatestModelCache.shared.refresh(provider, apiKey: key) else { return }
            await MainActor.run {
                guard let self, self.aiProvider == provider else { return }
                // The rows of Settings that name a model read it again.
                self.modelsVersion += 1
                self.peopleModelsChanged()
                let now = self.services.model(for: .notes)
                guard now != notes else { return }
                Log.info("The \(provider.displayName) model of the notes is now \(now)")
                self.rebuildPipeline()
            }
        }
    }

    /// The local server's address as typed, or Ollama's when it does not read as an address.
    var localServerBase: URL { LocalServer.url(from: localServerURL) ?? LocalServer.ollama }

    /// The settings the services are built from, read now: the same keys as the `@AppStorage` lines above.
    var services: ServiceSettings { .read(.standard, fullUserName: NSFullUserName()) }

    /// The Notes model, or nil without its key (or without a picked OpenRouter or local server model).
    var languageModel: (any LanguageModel)? { languageModel(for: .notes) }

    /// The model of a job (Settings > AI > Models), made from the settings of now. Nil as for the Notes model.
    func languageModel(for job: ModelJob) -> (any LanguageModel)? {
        services.languageModel(for: job, key: { keychain.get($0) }, usage: usage)
    }

    /// The model of one small step: the Small jobs model, else the step's own.
    func languageModel(for step: ModelJob.SmallStep) -> (any LanguageModel)? {
        services.languageModel(for: step, key: { keychain.get($0) }, usage: usage)
    }

    /// The provider changed: a model of the provider before is no model of the new one, for any job.
    func clearModels() {
        for job in ModelJob.allCases { self[model: job] = "" }
    }

    /// The saved model of a job, by its row.
    subscript(model job: ModelJob) -> String {
        get {
            switch job {
            case .notes: aiModel
            case .coach: aiModelCoach
            case .people: aiModelPeople
            case .chat: aiModelChat
            case .small: aiModelSmall
            }
        }
        set {
            switch job {
            case .notes: aiModel = newValue
            case .coach: aiModelCoach = newValue
            case .people: aiModelPeople = newValue
            case .chat: aiModelChat = newValue
            case .small: aiModelSmall = newValue
            }
        }
    }

    var mailSettings: MailSettings {
        MailSettings(from: coachEmailFrom.trimmingCharacters(in: .whitespaces), domain: mailDomain, europe: mailEurope,
                     region: mailRegion, accessKeyID: mailAccessKeyID)
    }

    /// Brings the people store (`people.json`) and the voice samples (`samples.json`) in step with the voice library,
    /// off the main thread, and lets them follow the library from then on. Only the main copy does this: a preview,
    /// Rehearsal, and a second copy write nothing. Until it is done, and when a file stops it, the voice library
    /// works alone, as before.
    private func startPeople() {
        let paths = paths, library = library
        let owner = ownerName.trimmingCharacters(in: .whitespaces).isEmpty ? NSFullUserName() : ownerName
        let notDuplicates = (UserDefaults.standard.string(forKey: "peopleNotDuplicates") ?? "").split(separator: "\n").map(String.init)
        Task.detached(priority: .utility) {
            guard let identity = PeopleMigration.runAtLaunch(paths: paths, library: library, ownerName: owner, notDuplicates: notDuplicates) else { return }
            library.identity = identity
            // The people have their ids: what the coach knows of a person goes to that person, and the records, the
            // commitments, and the org matches get the ids of their people (and lose none that an older build dropped).
            await MainActor.run {
                self.linkCoachPeople()
                self.refreshPeopleReferences()
                // The Gemini people wait for the directory read that the launch starts.
                if !self.refreshGoogleDirectory() { self.linkGeminiPeople() }
            }
        }
    }

    /// Brings the references to people in step with the people store: the ids in records and commitments, the
    /// labels after a rename or a merge, and the org matches by id. Off the main thread; each part compares before
    /// it writes, so it is safe to run at any time. `renamed` is a rename the owner made just now.
    func refreshPeopleReferences(renamed: (old: String, new: String)? = nil) {
        guard mode.does(.people), !isSecondCopy, let pipeline else { return }
        let paths = paths
        Task {
            let changed = await pipeline.refreshLabels(renamed: renamed)
            let people = library.identity?.people.people ?? []
            let records = await Task.detached(priority: .utility) { () -> [CallRecord] in
                do { try OrgMatches.linkPeople(paths: paths) } catch { Log.error("People: the org matches by id were not saved: \(error)") }
                return ProcessingQueue(paths: paths).allRecords()
            }.value
            linkCommitmentPeople(people, records: records)
            if changed > 0 { refresh() }
            linkCoachPeople()
            peopleReferencesReady = true
        }
    }

    /// Gives the pipeline the current keys and settings. The pipeline itself lives as long as the app, so a call in
    /// flight stays known to it; a second pipeline would process that call again.
    func rebuildPipeline() {
        refreshLatestModels()
        updateSharedAIKey()
        updateSharedServer()
        live.hidesNumbers = hidesNumbers
        let owner = ownerName.trimmingCharacters(in: .whitespaces).isEmpty ? NSFullUserName() : ownerName
        // A new name in Settings renames the owner as a person. The old name stays one of the owner's names, so the
        // owner's lines in old meetings are still the owner's.
        if let people = library.identity?.people {
            Task.detached(priority: .utility) {
                do { try people.setOwnerName(owner) } catch { Log.error("People: the owner's new name was not saved: \(error)") }
            }
        }
        let services = services
        let transcriber = services.transcriber(key: { keychain.get($0) }, usage: usage)
        let summarizer = services.summarizer(key: { keychain.get($0) }, usage: usage)
        let notifier = notifier
        if let pipeline {
            pipeline.configure(Pipeline.Configuration(transcriber: transcriber, summarizer: summarizer, ownerName: owner,
                                                      voiceFingerprints: voiceFingerprints, hidesNumbers: hidesNumbers))
            return
        }
        pipeline = Pipeline(paths: paths, transcriber: transcriber, library: library, embeddings: embeddings,
                            calendar: calendar, summarizer: summarizer, notify: { record in
                                Task { @MainActor in notifier.postNewVoices(record) }
                            }, ownerName: owner, voiceFingerprints: voiceFingerprints, hidesNumbers: hidesNumbers,
                            onStep: { [weak self] record in
                                Task { @MainActor in self?.update(record) }
                            },
                            onDetail: { [weak self] id, text in
                                Task { @MainActor in self?.stepDetails[id] = text }
                            },
                            onProgress: { [weak self] id, p in
                                Task { @MainActor in self?.progress[id] = p }
                            },
                            titles: { [paths, library] in Self.titleLines(for: $0, paths: paths, library: library) },
                            onDiscard: { [weak self] record in
                                Task { @MainActor in self?.forget(record) }
                            },
                            // The text on kept frames is read on this Mac. The pipeline ties it to the gate for heavy
                            // work: while a call records it goes on slowly, one frame at a time, and holds no note back.
                            screenStep: ScreenStep(reader: VisionScreenReader()),
                            onFailure: { [weak self] step in
                                Task { @MainActor in self?.countUsage(step) }
                            })
        pipeline.setForgetActions(forgetActions())
    }

    /// A meeting that is gone (deleted, or merged into another) leaves nothing behind outside this Mac: its
    /// archived recording and its public share links go too.
    private func forget(_ record: CallRecord) {
        if record.cloudKey != nil || record.cloudLeftovers?.isEmpty == false {
            if let archive = cloudArchive {
                Task { await archive.delete(record) }
            } else {
                // Remembered, and removed when its place is set up again.
                CloudArchive.rememberDeletes(of: record, paths: paths)
                Log.error("The backup copy of \(record.id) could not be removed: no backup is set up on this Mac. Mossad tries again when one is")
            }
        }
        stopSharing(callID: record.id)
        forgetCoaching(of: record.id)
        // Its moments go from each person's read, and its small talk from each person's list; a trait can fall below
        // the line. Then the reads are made again, and the next sync sends them.
        let paths = paths
        Task {
            await Task.detached(priority: .utility) {
                PersonaStore(paths: paths).forget(callID: record.id)
                SmallTalkStore(paths: paths).forget(callID: record.id)
            }.value
            coachVersion += 1
        }
    }

    /// Puts a record saved by the pipeline into the list, so the step shows while the call is processed.
    private func update(_ record: CallRecord) {
        // A list that is being read now may hold this record from before the save; read once more after it.
        if refreshing { refreshAgain = true }
        if let i = meetings.firstIndex(where: { $0.id == record.id }) {
            if meetings[i] != record { meetings[i] = record }
        } else {
            refresh()
        }
    }

    // MARK: Actions

    func deleteAllVoices() {
        do { try library.deleteAll() } catch { Log.error("Deleting voices failed: \(error)") }
        objectWillChange.send()
    }

    func skipCurrentCall() {
        if case .recording(_, let since) = status {
            forgetLiveChats(callID: CallRecorder.callID(for: since))
            reopenTicks(ofGoneCall: CallRecorder.callID(for: since))
        }
        let recorder = recorder
        CaptureQueue.queue.async {
            recorder.skip()
            Task { @MainActor in self.refresh() }
        }
        noteStop()
        status = .idle
        isPaused = false
        shownMute = .none
        stopLive()
        updater.callEnded()
        summarizeLiveChats()
    }

    /// After the recorder got its end, so a start that detection sends now comes behind it. An in-person recording is
    /// not the detector's call.
    private func noteStop() {
        if case .recording(let platform, let since) = status, platform != .inPerson { detection.ownerStopped(recordingSince: since) }
    }

    /// "Record this call" after a Stop.
    func recordStoppedCall() {
        guard case .idle = status, stoppedCall != nil else { return }
        detection.recordStoppedCall()
    }

    /// Ends the recording now and processes it. The detector still sees this call, so the same meeting does not start
    /// again until the call really ends; another meeting does, and the menu offers "Record this call".
    func stopCurrentCall() {
        let recorder = recorder
        CaptureQueue.queue.async {
            let recording = recorder.currentCallID
            guard let record = recorder.end(at: Date(), trimTo: nil, byPerson: true) else {
                // Too short to keep: its ticks go back to open.
                let gone = GoneCall.id(recording: recording, kept: nil)
                Task { @MainActor in self.refresh(); if let gone { self.reopenTicks(ofGoneCall: gone) } }
                return
            }
            // The stopped record goes into the list at once, so its row stops saying "recording".
            Task { @MainActor in self.update(record); self.refresh() }
            Task { @MainActor in self.endOfCall(record) }
        }
        noteStop()
        shownMute = .none
        status = .idle
        isPaused = false
        stopLive()
        updater.callEnded()
        summarizeLiveChats()
        forgetLiveCall(end: Date())
    }

    /// Quit during a call: closes the tracks and saves the call as recorded, so the next launch processes it.
    /// `done` runs on the capture queue.
    func endCallForQuit(_ done: @escaping @Sendable () -> Void) {
        // The live transcript saves its last text and its usage before the tracks close.
        stopLive()
        let recorder = recorder
        CaptureQueue.queue.async {
            _ = recorder.end(at: Date(), trimTo: nil, byPerson: true)
            done()
        }
    }

    /// Development hooks for screenshots, in a preview only, with nothing recorded or sent:
    /// `MOSSAD_LIVE=<live.json>` shows those lines and some audio levels for a meeting saved as recording,
    /// `MOSSAD_MUTED=1` shows the muted note (`last`: muted when last seen), `MOSSAD_PAUSED=1` the paused state,
    /// `MOSSAD_NOW=<call id>` shows the sidebar's Now card for that meeting (`MOSSAD_NOW_MINUTES` long so far,
    /// without a recording), and
    /// `MOSSAD_PROGRESS=upload|queued|summarizing` shows that progress for each meeting being processed.
    /// `--show-recording` shows the recording state (MOSSAD_RECORDING_PLATFORM=inPerson|zoom|teams|meet and
    /// MOSSAD_RECORDING_SECONDS pick it), and `--show-muted` the muted state.
    /// Called by `DevHooks` in a preview only.
    func applyLivePreview() {
        let env = ProcessInfo.processInfo.environment
        if CommandLine.arguments.contains("--show-recording") {
            let platform = env["MOSSAD_RECORDING_PLATFORM"].flatMap(Platform.init(rawValue:)) ?? .meet
            let seconds = env["MOSSAD_RECORDING_SECONDS"].flatMap(Double.init) ?? 75
            status = .recording(platform, since: Date().addingTimeInterval(-seconds))
        }
        if CommandLine.arguments.contains("--show-muted") { shownMute = .muted }
        if let path = env["MOSSAD_LIVE"], let transcript = try? LiveTranscript.load(from: URL(fileURLWithPath: path)) {
            live.show(transcript)
            for i in 0..<160 {
                let speech = { (phase: Double) -> Float in
                    let v = abs(sin(Double(i) * 0.37 + phase)) * abs(sin(Double(i) * 0.11 + phase * 2))
                    return v > 0.25 ? Float(0.02 + v * 0.12) : 0
                }
                recorder.meMeter.record(speech(0))
                recorder.themMeter.record(speech(1.7))
            }
        }
        if env["MOSSAD_MUTED"] != nil { shownMute = ShownMute(preview: env["MOSSAD_MUTED"]) }
        if env["MOSSAD_PAUSED"] == "1" { isPaused = true }
        if let id = env["MOSSAD_NOW"] {
            let minutes = env["MOSSAD_NOW_MINUTES"].flatMap(Double.init) ?? 12
            previewNow = NowCall(id: id, since: Date().addingTimeInterval(-minutes * 60))
        }
        // `MOSSAD_WAITING=1`: each meeting being processed waits for the call that records, with "Process now".
        if env["MOSSAD_WAITING"] == "1" {
            for r in meetings {
                guard let step = ProcessingStep(status: r.status) else { continue }
                var p = ProcessingProgress(step: step, started: Date().addingTimeInterval(-412))
                p.tracks = [.me: .uploading(nil), .them: .uploading(nil)]
                p.detail = "Waiting for the current call to end"
                p.waitsForCall = true
                progress[r.id] = p
                stepDetails[r.id] = p.detail
                waitingCalls.insert(r.id)
            }
        }
        if let state = env["MOSSAD_PROGRESS"] {
            for r in meetings {
                guard let step = ProcessingStep(status: r.status) else { continue }
                var p = ProcessingProgress(step: state == "summarizing" ? .summarizing : step, started: Date().addingTimeInterval(-134))
                let room = r.platform.isOneTrack
                switch state {
                case "upload": p.tracks = room ? [.me: .uploading(0.42)] : [.me: .done, .them: .uploading(0.42)]
                case "queued": p.tracks = room ? [.me: .queued] : [.me: .transcribing, .them: .queued]
                default: p.detail = "Claude is writing the summary"
                }
                progress[r.id] = p
            }
        }
    }

    /// Marks this moment of the call as important. Also bound to ⌃⌥B everywhere.
    func bookmarkCurrentCall() {
        guard case .recording = status, !isPaused else { return }
        let recorder = recorder
        CaptureQueue.queue.async {
            recorder.bookmark()
            Task { @MainActor in self.refresh() }
        }
        lastBookmark = Date()
    }

    /// Adds a bookmark from the player and returns its offset, so the note popover can name it. While this call
    /// records, the recorder marks the live moment; after the call, the saved call gets one at `offset`.
    func addBookmark(callID: String, at offset: TimeInterval) async -> TimeInterval? {
        let recorder = recorder
        let live: TimeInterval?? = await withCheckedContinuation { done in
            CaptureQueue.queue.async {
                guard recorder.currentRecord?.id == callID else { return done.resume(returning: .none) }
                done.resume(returning: .some(recorder.bookmark()))
            }
        }
        if let live {
            if live != nil { lastBookmark = Date() }
            refresh()
            return live
        }
        guard !refusedForMove(callID) else { return nil }
        await pipeline.addBookmark(callID: callID, offset: offset)
        refresh()
        return offset
    }

    /// The note of a bookmark: through the recorder while the call records, else on the saved call.
    func setBookmarkNote(callID: String, offset: TimeInterval, note: String) {
        let recorder = recorder
        Task {
            let live = await withCheckedContinuation { done in
                CaptureQueue.queue.async {
                    done.resume(returning: recorder.currentRecord?.id == callID && recorder.setBookmarkNote(at: offset, note))
                }
            }
            if !live, !refusedForMove(callID) { await pipeline.setBookmarkNote(callID: callID, offset: offset, note: note) }
            refresh()
        }
    }

    /// Records a meeting in a room through the mic, until Stop. Detection ignores calls meanwhile.
    func recordInPerson() {
        // The recovery at launch treats each call that still says "recording" as a crashed one.
        guard meetingsLoaded else { return afterLaunch { [weak self] in self?.recordInPerson() } }
        guard case .idle = status, isOn, !isInert else { return }
        let start = Date()
        status = .recording(.inPerson, since: start)
        isPaused = false
        shownMute = .none
        // A room has no link and no call app: nothing carries, and the decision is made before the live transcript.
        carryChoice(to: MoveAfterCall.Call(callID: CallRecorder.callID(for: start), platform: .inPerson, bundleID: nil, meetingID: nil, start: start))
        let recorder = recorder
        CaptureQueue.queue.async {
            do {
                let id = try recorder.beginManual(at: start)
                Task { @MainActor in
                    self.refresh()
                    await self.findInvite(callID: id, platform: .inPerson, meetingID: nil, start: start, recorder: recorder)
                }
            } catch {
                Log.error("Could not start the in-person recording: \(error)")
                Task { @MainActor in
                    self.notifier.postCannotRecord(FriendlyError(error, context: .recording), platform: .inPerson)
                    if case .recording(.inPerson, let since) = self.status, since == start { self.status = .idle }
                }
            }
        }
        startLive(reset: true)
    }

    func pauseCurrentCall() {
        guard case .recording = status else { return }
        let recorder = recorder
        CaptureQueue.queue.async { recorder.pause() }
        isPaused = true
        stopLive()
    }

    func resumeCurrentCall() {
        guard case .recording = status else { return }
        let recorder = recorder
        CaptureQueue.queue.async { recorder.resume() }
        isPaused = false
        startLive(reset: false)
    }

    /// Opens one streaming session per track. Billed while open, so only while recording and not paused.
    func startLive(reset: Bool) {
        stopLive()
        if reset { live.reset() } else { live.newSession() }
        if reset {
            liveFailures = 0
            liveCoverage = LiveCoverage()
        }
        guard case .recording(_, let since) = status else { return }
        // The carry of this call was decided before anything is sent (`show(.started)`, `recordInPerson`).
        assert(AppIdentity.current.isPreview || carry.decided == CallRecorder.callID(for: since), "the carry of this call is not decided yet")
        // A call for another profile, or one taken back from it: the streams never open again for it.
        let choice = self.choice(forCall: CallRecorder.callID(for: since))
        guard MoveAfterCall.allows(.liveTranscript, choice) else { liveOff = MoveAfterCall.liveOff(choice); return }
        guard liveTranscriptEnabled else { liveOff = .setting; return }
        guard let key = keychain.get(.assemblyai) else { liveOff = .noKey; return }
        // The two audio streams take about half a megabit of upload. On a network the owner marked to save data
        // (Low Data Mode), the call's own video and sound get all of it.
        guard !NetworkPath.shared.isConstrained else {
            liveOff = .lowData
            return Log.info("Live transcript is off: the network is in Low Data Mode")
        }
        liveOff = nil
        // In a room the mic hears everyone and there is no call audio: one stream, with speaker labels, shown
        // like call audio so each voice gets its own name.
        let room: Bool = if case .recording(.inPerson, _) = status { true } else { false }
        // A new call's stream starts with the file; after a pause it starts where the file is now.
        let themOffset = reset ? 0 : (room ? recorder.meDuration : recorder.themDuration)
        // Line times are seconds of the recording, as the written meeting counts them: a pause records nothing, so a
        // resumed session's clock starts where the file is now.
        liveStart = reset ? since : Date()
        liveFileOffset = themOffset
        if !reset { liveCoverage.started(at: themOffset) }
        let dir = paths.callDirectory(CallRecorder.callID(for: since))
        let themURL = dir.appendingPathComponent(room ? Track.me.fileName : Track.them.fileName)
        // Saved for the current_call tool in Chat and in other AI apps.
        live.fileURL = dir.appendingPathComponent(LiveTranscript.fileName)
        live.clock = { [weak self] in
            guard let self else { return nil }
            return LiveTranscript.Clock(recorded: self.liveRecorded, at: Date(), paused: self.isPaused)
        }
        // At once, so a reader after a resume does not count from the pause.
        live.save()
        let streams: [(Track, AudioSink)] = room ? [(.me, recorder.meSink)] : [(.me, recorder.meSink), (.them, recorder.themSink)]
        for (track, sink) in streams {
            let source: Track = room ? .them : track
            // The owner's mic on a call is silence while muted, and its times in the track are not used: its
            // silence is not sent. The stream that names voices keeps every sample, so its times stay the file's.
            let box = LiveSessionBox()
            let session = LiveTranscriber(apiKey: key, speakers: source == .them, skipsSilence: source == .me, onFailure: { [weak self] in
                Task { @MainActor in self?.liveSessionFailed() }
            }) { [weak self] message in
                // Audio that a slow network dropped is missing from the service's times.
                let dropped = box.session?.droppedSeconds ?? 0
                Task { @MainActor in
                    guard let self else { return }
                    self.live.apply(message, source: source, at: self.liveFileOffset + Date().timeIntervalSince(self.liveStart),
                                    audioOffset: source == .them ? themOffset + dropped : 0)
                }
            }
            box.session = session
            sink.set { buffer in session.send(buffer) }
            liveSessions.append(session)
        }
        liveOpened = Date()
        // A pause cancels the timer, so a resumed call starts it again; the recorder keeps only the first title.
        startLiveTitling(callID: CallRecorder.callID(for: since))
        if voiceFingerprints { startLiveNaming(callID: CallRecorder.callID(for: since), themURL: themURL, room: room) }
        startLiveHearing(callID: CallRecorder.callID(for: since))
    }

    /// Once per call, after about 5 minutes of live transcript, asks a small model for a provisional title so the
    /// menu and the list show it while the call runs. The summary's title replaces it.
    private func startLiveTitling(callID: String) {
        guard MoveAfterCall.allows(.liveTitle, choice(forCall: callID)) else { return }
        guard let llm = languageModel(for: .liveTitle) else { return }
        let titler = LiveTitler(llm: llm)
        let owner = ownerName
        liveTitling?.cancel()
        liveTitling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, let self, self.isRecording(callID), MoveAfterCall.allows(.liveTitle, self.choice(forCall: callID)) else { return }
            // A calendar title or the owner's title wins, so no model call is spent on a title nobody shows.
            let recorder = self.recorder
            let hasTitle = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                CaptureQueue.queue.async {
                    let r = recorder.currentRecord
                    done.resume(returning: r?.id != callID || r?.calendarTitle != nil || r?.customTitle != nil)
                }
            }
            guard !hasTitle else { return }
            let text = self.live.snapshot.text(owner: owner, since: nil)
            guard let title = await UsageContext.$callID.withValue(callID, operation: { await titler.title(transcript: text) }),
                  !Task.isCancelled, self.isRecording(callID) else { return }
            CaptureQueue.queue.async {
                recorder.setGeneratedTitle(title, forCall: callID)
                Task { @MainActor in self.refresh() }
            }
        }
    }

    /// After the call: the namer, the events around the call, and the chat runs are not needed any more. A chat
    /// answer still on its way keeps its own session and saves its chat.
    private func forgetLiveCall(end: Date) {
        // The choice stays for a new recording of the same call. A second end of the same call (the detector's, after
        // Stop) keeps what the first one kept.
        carry.ended(choice: carry.call.flatMap { c in callChoice.flatMap { $0.callID == c.callID ? $0.choice : nil } }, at: end)
        callChoice = nil
        liveNamer = nil
        liveCalendar = nil
        liveTitleWaiting = (nil, nil)
        liveChatSessions = [:]
    }

    /// The invite the live names use now: the pipeline's match with the call's times so far. Nil when the events
    /// around the call are not known yet, or in a room.
    func liveInvite(callID: String) -> (title: String, people: [String])? {
        guard let c = liveCalendar, c.callID == callID, c.platform != .inPerson else { return nil }
        let end = max(Date(), c.start.addingTimeInterval(1800))
        guard let match = CalendarMatcher.match(for: c.platform, meetingID: c.meetingID, titleKey: c.titleKey, start: c.start, end: end, in: c.events)
        else { return nil }
        let people = CallInvite(event: match.event, sure: match.sure)?.guests.filter { !$0.declined && $0.person }.compactMap { $0.name ?? $0.email } ?? []
        return (match.event.title, people)
    }

    /// Seconds of the recording so far: the clock of the live lines.
    var liveRecorded: TimeInterval { max(recorder.meDuration, recorder.themDuration) }

    private func isRecording(_ callID: String) -> Bool {
        if case .recording(_, let since) = status { return CallRecorder.callID(for: since) == callID }
        return false
    }

    /// Every 20 s, names the call's voices that the voice library knows, for the live transcript and current_call.
    /// A name can change or go as a voice says more; the earlier lines of that voice follow it.
    private func startLiveNaming(callID: String, themURL: URL, room: Bool) {
        let namer = liveNamer.flatMap { $0.callID == callID ? $0.namer : nil } ?? LiveSpeakerNamer(library: library, provider: embeddings, room: room)
        liveNamer = (callID, namer)
        liveNaming?.cancel()
        liveNaming = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let snapshot = self?.live.snapshot, !Task.isCancelled else { return }
                // A hot Mac needs its processor for the call; the names can wait.
                let thermal = ProcessInfo.processInfo.thermalState
                if thermal == .serious || thermal == .critical { continue }
                let calendar = self?.liveCalendar.flatMap { $0.callID == callID ? $0 : nil }
                let names = await Task.detached(priority: .utility) {
                    let invite = calendar.flatMap { CallInvite.live(platform: $0.platform, meetingID: $0.meetingID, titleKey: $0.titleKey, start: $0.start, now: Date(), events: $0.events) }
                    return await namer.names(for: snapshot, themURL: themURL, invite: invite)
                }.value
                guard !Task.isCancelled, names != snapshot.names else { continue }
                self?.live.setNames(names)
            }
        }
    }

    /// A live session lost its connection. The recording goes on; new sessions open where the tracks are now, after a
    /// wait that grows with each failure in a row, and no more after six (a refused key would fail without end).
    private func liveSessionFailed() {
        guard !liveSessions.isEmpty, liveRestart == nil else { return }
        liveCoverage.stopped(at: liveRecorded)
        if let opened = liveOpened, Date().timeIntervalSince(opened) > 120 { liveFailures = 0 }
        guard liveFailures < 6 else { return Log.error("Live transcript: giving up for this call after \(liveFailures) failures") }
        liveFailures += 1
        let delay = min(5 * pow(2, Double(liveFailures - 1)), 300)
        liveRestart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.liveRestart = nil
            if case .recording = self.status, !self.isPaused { self.startLive(reset: false) }
        }
    }

    func stopLive() {
        liveRestart?.cancel()
        liveRestart = nil
        live.save()
        // No later save: the pipeline removes `live.json`, and a save two seconds after the last words put it back.
        live.fileURL = nil
        liveNaming?.cancel()
        liveNaming = nil
        liveTitling?.cancel()
        liveTitling = nil
        stopLiveHearing()
        recorder.meSink.set(nil)
        recorder.themSink.set(nil)
        liveSessions.forEach { $0.stop() }
        if let opened = liveOpened, !liveSessions.isEmpty {
            let seconds = Date().timeIntervalSince(opened) * Double(liveSessions.count)
            let id = meetings.first { $0.status == .recording }?.id
            UsageContext.$callID.withValue(id) { usage.record(service: .assemblyai, purpose: .live, model: nil, audioSeconds: seconds) }
        }
        liveOpened = nil
        liveSessions = []
    }

    /// Turns detection and recording off until a time (nil: until turned on again). A call being recorded
    /// ends normally and is processed.
    func turnOff(until date: Date?) {
        offUntil = date?.timeIntervalSince1970 ?? .infinity
        if isRecording { stopCurrentCall() }
        detection.stop()
        scheduleTurnOn()
        objectWillChange.send()
        Log.info("Mossad turned off" + (date.map { " until \($0.formatted())" } ?? ""))
    }

    /// Settings › Recording: an empty do-not-record list. Also ends the block that a damaged list causes, at once.
    func resetNoRecordList() {
        noRecord.reset()
        noRecordGate.update(book: NoRecordBook.forGate(own: noRecord, others: otherNoRecord.map(\.book)))
        do { try noRecord.save(to: paths.noRecord) } catch { Log.error("Saving the do-not-record list failed: \(error)") }
        Log.info("The do-not-record list was reset")
    }

    func announceWaitingRecording(_ p: PendingRecording) { notifier.postRecordingWaiting(p) }

    /// Tells the owner, one time for each file, that a damaged file was set aside and what starts empty.
    func announceSetAsideFiles() {
        for r in StoredFile.takeUntold(in: [paths.voices, paths.coach, paths.commitments, paths.shares, paths.chats]) {
            Log.error("\(r.file) could not be read and was set aside as \(r.kept)")
            notifier.postSetAside(r)
        }
    }

    func setRecording(_ choice: RecordingChoice, for meeting: UpcomingMeeting) {
        noRecord.set(choice, for: meeting)
        noRecord.removeExpired(now: Date())
        noRecordGate.update(book: NoRecordBook.forGate(own: noRecord, others: otherNoRecord.map(\.book)))
        do { try noRecord.save(to: paths.noRecord) } catch { Log.error("Saving the recording choice failed: \(error)") }
    }

    func turnOn() {
        offUntil = 0
        resumeTimer?.invalidate()
        resumeTimer = nil
        // Before the launch finished, `finishLaunch` starts detection: the interrupted calls are recovered first.
        if !isInert, meetingsLoaded { detection.start() }
        objectWillChange.send()
        Log.info("Mossad turned on")
    }

    /// Turns Mossad back on when an "off until" time passes, also after a restart.
    private func scheduleTurnOn() {
        resumeTimer?.invalidate()
        guard let date = offUntilDate else { return }
        resumeTimer = Timer.scheduledTimer(withTimeInterval: max(1, date.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.turnOn() }
        }
    }

    func open(_ section: Section) {
        navigation.jumpNext()
        go(to: section)
        showWindow()
    }

    func open(coach page: CoachPage) {
        navigation.jumpNext()
        coachPage = page
        section = .coach
        showWindow()
    }

    /// Opens the People page on one person; the page picks the name up when it loads.
    /// Opens a person's page by the name, or by the id in the people store: an id gives the person's name of now,
    /// and any other name a saved person surely is gives that person.
    func openPerson(_ name: String) {
        let refs = PersonReferences(people: library.identity?.people.people ?? [])
        personToOpen = refs.id(for: name).flatMap(refs.name(of:)) ?? name
        personRequests += 1
        navigation.jumpNext()
        open(.people)
    }

    /// Every way to open a meeting comes here, so Calendar mode opens it too (see `MeetingsView`).
    func openMeeting(_ callID: String) {
        if !MeetingOpenRoute.keepsSeek(for: seekRequest?.callID, opening: callID) { seekRequest = nil }
        if seekRequest == nil { lastMoment = nil }
        navigation.jumpNext()
        section = .meetings
        selectedMeetingID = callID
        meetingToOpen = callID
        showWindow()
    }

    func openNaming(_ callID: String) {
        openMeeting(callID)
        namingCallID = callID
    }

    func applyNames(callID: String, names: [String: String], emails: [String: String] = [:]) {
        guard !refusedForMove(callID) else { return }
        Task {
            await pipeline.applyNames(callID: callID, names: names, emails: emails)
            refresh()
        }
    }

    /// The owner's own title; nil or blank goes back to the automatic one.
    func setTitle(callID: String, _ title: String?) {
        guard !refusedForMove(callID) else { return }
        Task {
            await pipeline.setTitle(callID: callID, title)
            refresh()
        }
    }

    func setTags(callID: String, _ tags: [String]) {
        guard !refusedForMove(callID) else { return }
        Task {
            await pipeline.setTags(callID: callID, tags)
            refresh()
        }
    }

    /// Deletes one shared screen of a meeting: its picture, its entry in the frames list, and its line in the
    /// transcript. The note is written again.
    func deleteScreen(callID: String, file: String) {
        guard !isSecondCopy, !refusedForMove(callID) else { return }
        Task {
            await pipeline.deleteScreen(callID: callID, file: file)
            // After the file is gone, so a decode that was on its way cannot put the picture back in memory.
            FrameThumbnails.shared.forget(FrameIndex.folder(in: paths.callDirectory(callID)).appendingPathComponent(file))
            refresh()
        }
    }

    /// Opens a meeting and plays it from a time.
    func openMeeting(_ callID: String, at time: TimeInterval) {
        seekRequest = SeekRequest(callID: callID, at: time)
        openMeeting(callID)
    }

    /// Opens a meeting's Screens tab on one frame.
    func openScreen(_ callID: String, file: String) {
        seekRequest = SeekRequest(callID: callID, at: 0, play: false, mark: false, screen: file)
        openMeeting(callID)
    }

    /// Opens a meeting's transcript at a moment and marks the line, without playing.
    func showMoment(_ callID: String, at time: TimeInterval) {
        seekRequest = SeekRequest(callID: callID, at: time, play: false)
        openMeeting(callID)
    }


    func startChat() {
        newChatRequest += 1
        open(.chat)
    }

    /// The answer, with what it did or proposes (`ChatActions`): the app's own chat can act, the MCPs cannot.
    func chatAnswer(_ question: String, history: [ChatMessage], about callID: String? = nil, earlier: [ChatActionRecord] = [],
                    questionID: UUID = UUID(), onAction: (@Sendable (ChatActionRecord) -> Void)? = nil,
                    onStep: @escaping @Sendable (String) -> Void) async throws -> ChatReply {
        guard let llm = languageModel(for: .chat) else { throw MissingAPIKey(service: aiProvider.displayName) }
        // The chat's `remember` tool writes the coach's profile.
        defer { coachVersion += 1 }
        // The call that records now carries the owner's choice from memory, as every other gate reads it: the list's
        // copy of its record gets the mark only after the recorder's write and a refresh.
        let records = meetings.map { r -> CallRecord in
            guard r.status == .recording, let to = choice(forCall: r.id).moveTo else { return r }
            var m = r
            m.moveTo = to
            return m
        }
        return try await ChatAgent(llm: llm, ownerName: ownerName).answer(question, history: history, records: records, paths: paths,
                                                                          about: callID, personaTraits: personasOn,
                                                                          actions: isInert ? nil : chatActionHost, earlier: earlier, questionID: questionID,
                                                                          onAction: onAction, liveOff: liveOff,
                                                                          onStep: onStep)
    }

    /// Writes the chat's short summary for later chats to recall, and syncs it.
    func summarizeChat(_ id: UUID) {
        guard let llm = languageModel(for: .chat), let chat = chats.all().first(where: { $0.id == id }) else { return }
        let owner = ownerName, store = chats
        Task {
            guard let summary = try? await ChatAgent(llm: llm, ownerName: owner).summarize(chat) else { return }
            guard var latest = store.all().first(where: { $0.id == id }) else { return }
            latest.summary = summary
            try? store.save(latest)
            syncNow()
        }
    }

    /// Opens a `mossad://call/<id>?t=<seconds>` link from a chat answer, and the places of the chat's receipts:
    /// `mossad://series/<id>`, `mossad://person/<id>`, `mossad://tasks`.
    func openLink(_ url: URL) -> Bool {
        if let place = MossadLink.place(url) {
            let id = place.id
            switch place.kind {
            case "series" where !id.isEmpty: openSeries(id)
            case "person" where !id.isEmpty: openPerson(id)
            case "tasks": open(.commitments)
            default: return false
            }
            return true
        }
        guard let link = ChatLink.parse(url), meetings.contains(where: { $0.id == link.callID }) else { return false }
        if let at = link.at { openMeeting(link.callID, at: at) } else { openMeeting(link.callID) }
        return true
    }

    /// Shows every meeting with this tag.
    func showTag(_ tag: String) {
        // Quoted when it has more words, so they are read as one tag and not as words to search for.
        meetingQuery = TagToken.query(tag)
        open(.meetings)
    }

    func deleteMeeting(_ callID: String) {
        guard !isSecondCopy else { return }
        Task {
            // A meeting whose move waits: the move is cancelled first when it still can be; else nothing changes.
            guard await cancelMoveBeforeDelete(callID) else { return }
            // The pipeline first: it refuses a call that is still processing, and then the cloud copy must stay.
            // It gives back the record from disk, which has the archive key even when the list here is older.
            // Everything Mossad made of it goes too (`CallForget`), step by step; a quit in the middle goes on at the
            // next launch.
            if await pipeline.deleteMeeting(callID: callID) != nil {
                coachVersion += 1
                if selectedMeetingID == callID { selectedMeetingID = nil }
                refresh()
            }
        }
    }

    /// The voices stay in the transcript as letters, but the call stops asking for their names.
    func dismissSpeakers(callID: String, keys: [String]) {
        Task {
            await pipeline.dismissSpeakers(callID: callID, keys: keys)
            refresh()
        }
    }

    /// Asks for skipped voices again.
    func restoreSpeakers(callID: String, keys: [String]) {
        Task {
            await pipeline.restoreSpeakers(callID: callID, keys: keys)
            refresh()
        }
    }

    /// Uploads finished recordings and removes old local copies, off the main actor. While a move of the backups
    /// is asked for, it then goes on with the move.
    func syncCloud() {
        // One loop at a time: two would upload the same recording together.
        guard mode.does(.backup), let pipeline else { return }
        // A request during a loop runs one more loop after it, so a recording finished meanwhile is not left out.
        if cloudSyncing { cloudSyncAgain = true; return }
        // A move that was asked for starts when the server is ready. Until then this pass works as before.
        if backupMoveRequested { startRequestedMove() }
        guard let archive = cloudArchive else { return }
        let days = backupChoice == .none ? nil : cloudKeepLocalDays
        // While a move is asked for, old copies stay until its end, also in a pass that cannot run it now
        // (a call records, or the server is not ready).
        let pending = backupMovePending && canMoveBackups
        let moving = pending && serverKeepsRecordings && backupMoveMayRun
        // The run belongs to this server: a change of server or a disconnect during it stops it.
        if moving { backupRunServerID = serverID }
        if pending, !serverKeepsRecordings { backupMoveWaitsForServer() }
        cloudSyncing = true
        Task.detached(priority: .utility) {
            let report = await archive.sync(keepLocalDays: days, pipeline: pipeline, holdLeftovers: pending)
            var move: CloudArchive.MoveReport?
            if moving {
                move = await archive.move(from: .bucket, to: .server, pipeline: pipeline,
                                          shouldContinue: { await MainActor.run { self.backupMoveMayRun } },
                                          progress: { done, total in
                    // Only while this pass runs: a late message must not bring the bar back after the end.
                    Task { @MainActor in if self.cloudSyncing, self.backupMovePending { self.backupMoveProgress = (done, total) } }
                })
            }
            await MainActor.run {
                self.cloudSyncing = false
                self.note(report)
                if let move { self.finishBackupMove(move) }
                if report.uploaded > 0 || move != nil { self.refresh() }
                if self.cloudSyncAgain {
                    self.cloudSyncAgain = false
                    self.syncCloud()
                }
            }
        }
    }

    @Published private(set) var cloudSyncing = false
    var cloudSyncAgain = false

    /// The text for a call in progress: the live sub-step, or the step name.
    func progressText(_ r: CallRecord) -> String? {
        // While uploading, the list and the menu show the percent of the track that is furthest behind.
        if let p = progress[r.id], p.step == .transcribing, p.detail == nil, let t = p.slowestUpload,
           let line = p.trackLine(t, service: transcriptionProvider.displayName, platform: r.platform) {
            return line
        }
        return stepDetails[r.id] ?? ProcessingStep(status: r.status)?.title
    }

    /// A new summary from Claude for a finished meeting; the transcript and names stay.
    /// Once: new summaries for the last 90 days' calls from before topics, kinds, and outcomes, so Analytics has them.
    func backfillSummaries() {
        guard !UserDefaults.standard.bool(forKey: "summaryBackfill2026") else { return runQuestionPass() }
        UserDefaults.standard.set(true, forKey: "summaryBackfill2026")
        let since = Date().addingTimeInterval(-90 * 86_400)
        let ids = meetings.filter { $0.status == .written && $0.start >= since && ($0.kind == nil || $0.tags.isEmpty || $0.hasOutcomes == nil) }.map(\.id)
        Log.info("Writing new summaries for \(ids.count) recent calls")
        Task(priority: .background) {
            for id in ids { await track { await self.pipeline.regenerateSummary(id) } }
            refresh()
            runQuestionPass()
        }
    }

    /// Once, after the editorial update: old meetings get a generated title and the times of their decisions.
    /// One meeting at a time, newest first, at utility priority, and never while a call records. The flag is set
    /// when the run ends, so a quit part way continues next launch with the meetings still due.
    func backfillTitlesAndDecisionTimes() {
        let key = "summaryBackfill2026-11"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let ids = SummaryBackfill.due(meetings).map(\.id)
        guard !ids.isEmpty else { return UserDefaults.standard.set(true, forKey: key) }
        Log.info("Updating \(ids.count) older meetings with titles and decision times")
        Task(priority: .background) { [weak self] in
            let began = Date()
            let done = Set(ids)
            let result = await SummaryBackfill.run(ids: ids) { [weak self] id in
                // Wait out a call; the phone and the owner come first.
                while let self, await self.isRecording { try? await Task.sleep(for: .seconds(30)) }
                guard let self else { return false }
                return await self.runBackfill(id)
            }
            let updated = result.updated
            // Not marked done, so the meetings still due continue next launch.
            if result.paused { Log.info("Backfill paused after \(SummaryBackfill.maxConsecutiveFailures) failures; it continues next launch") }
            else { UserDefaults.standard.set(true, forKey: key) }
            guard let self else { return }
            let cost = self.usage.all().filter { $0.date >= began && $0.purpose == .summary && $0.callID.map(done.contains) == true }.compactMap(\.costUSD).reduce(0, +)
            Log.info("Updated \(updated) meetings" + (cost > 0 ? String(format: " (about $%.2f)", cost) : ""))
            self.refresh()
        }
    }

    private func runBackfill(_ id: String) async -> Bool {
        var ok = false
        await track { ok = await self.pipeline.backfill(id) }
        return ok
    }

    func transcribeAgain(_ id: String, speakers: Int?) {
        guard !refusedForMove(id) else { return }
        Task(priority: .utility) { await track { await self.pipeline.transcribeAgain(id, speakers: speakers) } }
    }

    func restorePreviousTranscript(_ id: String) {
        guard !refusedForMove(id) else { return }
        Task(priority: .utility) { await track { await self.pipeline.restorePreviousTranscript(id) } }
    }

    func regenerateSummary(_ id: String) {
        guard !refusedForMove(id) else { return }
        Task(priority: .utility) { await track { await self.pipeline.regenerateSummary(id) } }
    }

    /// Joins the meetings into the earliest one and opens it.
    func mergeMeetings(_ ids: [String]) {
        guard !isSecondCopy, !ids.contains(where: refusedForMove) else { return }
        Task {
            let merged = await pipeline.merge(callIDs: ids)
            refresh()
            if let merged { selectedMeetingID = merged }
        }
    }

    /// A person's new name reaches every past meeting and note.
    func renamePerson(_ old: String, to new: String) {
        guard !isSecondCopy else { return }
        // With the people store, the rename is in people.json already; this brings the labels in step.
        refreshPeopleReferences(renamed: (old, new))
    }

    /// The owner said the two people of a pair are other people: kept on both, by id, in the people store.
    func markDistinct(_ pair: PeopleDuplicates.Pair) {
        guard !isSecondCopy, let people = library.identity?.people else { return }
        Task.detached(priority: .utility) {
            guard let (a, b) = PeopleDuplicates.people(of: pair, among: people.people) else { return }
            do { try people.setDistinct(a, b) } catch { Log.error("People: \"not the same person\" was not saved: \(error)") }
        }
    }

    /// Meetings that used a saved person's email as the name get the person's name instead.
    func relinkEmails() {
        let pairs = library.profiles.flatMap { p in p.emails.map { ($0, p.name) } }
        guard !pairs.isEmpty, !isSecondCopy else { return }
        Task {
            for (email, name) in pairs where email != name { await pipeline.renamePerson(email, to: name) }
            refresh()
        }
    }

    /// "Process now": the rest of this call's steps run at once, behind the call that records, at the lowest
    /// priority. No question first: the owner asked for it, and the live recording is not touched.
    func processNow(_ callID: String) {
        HeavyWorkGate.shared.release(callID)
        waitingCalls.remove(callID)
        Log.info("Process now: \(callID) runs during the call")
    }

    func retry(_ callID: String) {
        guard !refusedForMove(callID) else { return }
        Task(priority: .utility) {
            await track { await self.pipeline.retry(callID) }
        }
    }

    // MARK: Internals

    /// Runs on the capture queue.
    private nonisolated func capture(_ event: DetectorEvent, processIDs: [AudioObjectID], meetingID: String?, recorder: CallRecorder) {
        switch event {
        case .started(let platform, let bundleID, let at):
            // An in-person recording owns the mic until the person stops it.
            if recorder.isManual {
                Log.info("\(platform.displayName) started during an in-person recording; it keeps recording the room")
                return
            }
            Log.info("Call started: \(platform.displayName) (\(bundleID))")
            do {
                let id = try recorder.begin(platform: platform, bundleID: bundleID, processIDs: processIDs, meetingID: meetingID, at: at)
                Task { @MainActor in
                    self.refresh()
                    await self.findInvite(callID: id, platform: platform, meetingID: meetingID, start: at, recorder: recorder)
                }
            } catch {
                Log.error("Could not start recording: \(error)")
                Task { @MainActor in
                    self.notifier.postCannotRecord(FriendlyError(error, context: .recording), platform: platform)
                    // Only clear the status of this call, never of a newer one.
                    if case .recording(_, let since) = self.status, since == at { self.status = .idle } else { self.failedStarts.insert(at) }
                }
            }
        case .ended(let at, let trimTo):
            if recorder.isManual { return }
            Log.info("Call ended")
            // The id of the record the recorder holds: `at` is the end of the call, not its id. A call that the owner
            // already stopped has no record here, and its ticks stay.
            let recording = recorder.currentCallID
            guard let record = recorder.end(at: at, trimTo: trimTo) else {
                // A short call is deleted, so its row must leave the list too, or it still looks live; its ticks go
                // back to open.
                let gone = GoneCall.id(recording: recording, kept: nil)
                Task { @MainActor in self.refresh(); if let gone { self.reopenTicks(ofGoneCall: gone) } }
                return
            }
            Task { @MainActor in self.update(record); self.refresh() }
            Task { @MainActor in self.endOfCall(record) }
        case .marked:
            break
        }
    }

    /// The end of a kept call: processed here, or moved as "recorded" to the profile it is for, or held for the owner.
    func endOfCall(_ record: CallRecord) {
        // The owner's latest choice, in memory, is read after the recorder's last write: a choice in the same instant as
        // the end that missed the record is written now, before anything else reads the mark.
        let latest: MoveAfterCall.Choice? = if let c = callChoice, c.callID == record.id { c.choice } else { carry.keptChoice(of: record.id) }
        let settled = MoveAfterCall.settled(record, latest: latest)
        if settled.moveTo != record.moveTo {
            Task { @MainActor in
                // The pipeline refuses nothing here but a call in flight, which an ended call is not yet.
                _ = await pipeline.setMoveTarget(callID: record.id, settled.moveTo)
                refresh()
                endOfCall(settled)
            }
            return
        }
        switch MoveAfterCall.atEnd(record, latest: latest, targets: moveTargets.map(\.id)) {
        case .process:
            // Utility: the next call may start in the same minute, and the call app comes first.
            Task(priority: .utility) { @MainActor in await self.track { await self.pipeline.process(record.id) } }
        case .move(let to):
            // A recording that held two calls is cut first, and each part is held for the owner: Mossad does not know
            // for which call the choice was made.
            guard CutPlan.waits(record) else { return moveAfterCall(record.id, to: to) }
            Task(priority: .utility) { @MainActor in
                let ids = await pipeline.cutIfNeeded(callID: record.id)
                refresh()
                if ids == [record.id] { moveAfterCall(record.id, to: to) } else { checkMoves() }
            }
        case .hold:
            // A guess is held with its reason saved (`MoveEnded`, `.notSure`): the row asks the owner. Cut first, if it
            // held two calls: each part is held the same way.
            guard CutPlan.waits(record) else { return checkMoves() }
            Task(priority: .utility) { @MainActor in
                _ = await pipeline.cutIfNeeded(callID: record.id)
                refresh()
                checkMoves()
            }
        case .nothing:
            break
        }
    }

    /// The live call's invite, so it shows its real title while it runs instead of "Google Meet call".
    private func findInvite(callID: String, platform: Platform, meetingID: String?, start: Date, recorder: CallRecorder) async {
        let read = await calendar.read(from: start.addingTimeInterval(-900), to: start.addingTimeInterval(5400))
        // A slow read for a call that has ended must not replace the calendar of the call that records now.
        guard isRecording(callID) else { return }
        // A code or a title key the windows showed while the calendar was read is kept.
        let waiting = liveTitleWaiting
        liveTitleWaiting = (nil, nil)
        liveCalendar = (callID, platform, meetingID ?? waiting.link, start, read.events, waiting.key, read.whole)
        applyLiveInvite(callID: callID, recorder: recorder)
    }

    /// The live call's invite by the matcher with what is known now, as main showed it. Only a link that a whole read holds
    /// no event of takes an invite away (an unplanned call).
    private func applyLiveInvite(callID: String, recorder: CallRecorder) {
        guard let c = liveCalendar, c.callID == callID else { return }
        let found = CalendarMatcher.match(for: c.platform, meetingID: c.meetingID, titleKey: c.titleKey, start: c.start,
                                          end: c.start.addingTimeInterval(1800), in: c.events)
        guard found != nil || (c.meetingID != nil && c.whole) else { return }
        CaptureQueue.queue.async {
            if let found { recorder.setCalendar(found.event, sure: found.sure, forCall: callID) } else { recorder.clearCalendar(forCall: callID) }
            Task { @MainActor in self.refresh() }
        }
    }

    /// The code (`link`) or the key of the title the call's Meet window shows: the live invite is matched again with it.
    private func liveTitleSeen(link: String?, key: String?) {
        guard var c = liveCalendar else {
            // The calendar read has not answered yet: it takes these when it does.
            liveTitleWaiting = (liveTitleWaiting.link ?? link, liveTitleWaiting.key ?? key)
            return
        }
        guard isRecording(c.callID), c.platform == .meet, c.meetingID == nil || link == nil else { return }
        if let link { c.meetingID = link }
        if let key { c.titleKey = key }
        liveCalendar = c
        applyLiveInvite(callID: c.callID, recorder: recorder)
    }

    /// "Not a call": no more warnings for this app and reason for the rest of the day, also after a restart.
    private func quietUnconfirmed(_ call: UnconfirmedCall) {
        let now = Date()
        let until = UnconfirmedDismissals.endOfDay(after: now)
        var answers = UnconfirmedDismissals(data: MacDefaults.store.data(forKey: "notACall"))
        answers.add(call, until: until, now: now)
        MacDefaults.store.set(answers.data, forKey: "notACall")
        detection.dismissUnconfirmed(call, until: until)
    }

    /// Call starts whose recording failed, by start time, until the UI has seen them.
    private var failedStarts: Set<Date> = []

    private func show(_ event: DetectorEvent, meetingID: String?) {
        if case .recording(.inPerson, _) = status { return }
        switch event {
        case .started(let platform, let bundleID, let at):
            notifier.clearUnconfirmed()
            // The failure can arrive first: a recording that did not start must not show as one.
            if failedStarts.remove(at) != nil { return }
            status = .recording(platform, since: at)
            isPaused = false
            shownMute = .none
            // Before the live transcript and any other send, from the detector's own values: the same call going on
            // keeps the owner's choice, for sure or as a guess.
            carryChoice(to: MoveAfterCall.Call(callID: CallRecorder.callID(for: at), platform: platform, bundleID: bundleID,
                                               meetingID: meetingID, start: at))
            startLive(reset: true)
        case .ended(let at, _):
            failedStarts.removeAll()
            updater.callEnded()
            summarizeLiveChats()
            forgetLiveCall(end: at)
            status = .idle
            isPaused = false
            shownMute = .none
            stopLive()
        case .marked:
            break
        }
    }

    /// A mark in the recording, as a line for the owner. A call that is kept off the record has no marks to show.
    private func showChange(link: String?, platform: Platform, sure: Bool, at: Date, callLink: String?) {
        guard case .recording(let current, let since) = status, current != .inPerson else { return }
        // The call's own read ends 90 minutes after its start; the app's list has the rest of the day.
        let next = LiveMeetingChange.after(liveChange, link: link, platform: platform, sure: sure, at: at, callLink: callLink, callStart: since,
                                           events: (liveCalendar?.events ?? []) + calendarEvents,
                                           noRecord: NoRecordBook.forGate(own: noRecord, others: otherNoRecord.map(\.book)))
        if next != liveChange { liveChange = next }
    }

    private func track(_ work: @escaping () async -> Void) async {
        guard !isSecondCopy else { return }
        processing += 1
        refresh()
        await work()
        makeMissingRecordings()
        syncCloud()
        runCoach()
        runCommitments()
        runNextTimeCheck()
        syncNow()
        processing -= 1
        refresh()
    }

    /// Processes calls waiting in the queue, such as a recording that arrived from the iPhone.
    func processPending() {
        guard mode.does(.queue) else { return }
        Task(priority: .utility) { await track { await self.pipeline.runPending() } }
    }

    /// A meeting written while the next call recorded has no recording yet (the encode waited). Each time some
    /// work ends and no call records, the missing ones are made, one run at a time, and then archived.
    private func makeMissingRecordings() {
        guard mode.does(.backup), !isRecording, !makingRecordings else { return }
        makingRecordings = true
        let audio = paths.audio
        Task(priority: .background) { [weak self] in
            // A recording whose backup is not in reach (another server) is made again from its raw tracks.
            let archive = self?.cloudArchive
            let missing = await Task.detached(priority: .background) {
                Recording.missing(audioRoot: audio, hasBackup: { archive?.holds($0) ?? false })
            }.value
            for dir in missing {
                // A call that starts meanwhile gets the processor; the rest waits for the next time.
                guard let self, !self.isRecording else { break }
                // Encoding an hour of audio takes seconds, so this stays off the main actor.
                await Task.detached(priority: .background) { Recording.makeIfMissing(in: dir) }.value
            }
            self?.makingRecordings = false
            if !missing.isEmpty { self?.syncCloud() }
        }
    }

    /// A meeting that a worker finished while it could not read the calendar gets its invite: at each housekeeping
    /// (the first runs at launch), so a Google read that failed is tried again within the hour. With one profile (no registry
    /// file) nothing is read.
    private func lookAgainForInvites() {
        guard WorkerCalendar.looksAgainAtLaunch(registry: profiles.state, macCalendar: .macCalendar, googleCalendar: google.has(.calendar)),
              let pipeline else { return }
        Task { if await pipeline.matchUnknownInvites() > 0 { self.refresh() } }
    }

    /// The meetings of the last 14 days written before the voices checked their invite are matched again, once each
    /// (`Pipeline.recheckInvites`): never while a call records, and a call that starts ends the pass.
    private func recheckInvites() {
        guard mode.does(.upkeep), !isRecording, !recheckingInvites, let pipeline else { return }
        recheckingInvites = true
        Task(priority: .utility) { [weak self] in
            let changed = await pipeline.recheckInvites(stop: { [weak self] in await MainActor.run { self?.isRecording ?? true } })
            self?.recheckingInvites = false
            if changed > 0 { self?.refresh() }
        }
    }

    private var recheckingInvites = false

    private func runHousekeeping() async {
        checkMoves()
        consumeBackupMoveRequest()
        lookAgainForInvites()
        recheckInvites()
        await track { await self.pipeline.runPending() }
        let audio = paths.audio, days = deleteRecordings ? max(1, recordingDays) : nil, tracks = max(1, rawTracksDays)
        // Only a backup that this Mac can read counts as "the recording exists": a mark for another server does not.
        let archive = cloudArchive
        if mode.does(.retention) { await Task.detached(priority: .background) {
            Retention.sweep(audioRoot: audio, rawTracksAfterDays: tracks, recordingsAfterDays: days, hasBackup: { archive?.holds($0) ?? false })
        }.value }
        runCoach()
        runCommitments()
        runNextTimeCheck()
        syncNow()
        refreshGoogleDirectory()
    }

    private func requestPermissions() {
        WindowTitleProbe.requestAccess()
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            if !granted { Log.error("Microphone access denied") }
        }
        Task {
            if !(await macCalendar.requestAccess()) { Log.error("Calendar access denied") }
        }
        notifier.requestAuthorization()

        // System Audio Recording: show the one-time prompt now, not in the first call.
        permissions.requestSystemAudioIfNeeded()

        // Automation: ask each browser once, now and whenever a browser starts. The tab probe
        // itself never asks, so a prompt can never block detection during a call.
        for app in NSWorkspace.shared.runningApplications { primeAutomation(app.bundleIdentifier) }
        browserLaunchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            Task { @MainActor in self?.primeAutomation(id) }
        }
    }

    private func primeAutomation(_ bundleID: String?) {
        guard let bundleID, case .browser(let base) = MeetingMatcher.appKind(bundleID: bundleID), base == bundleID else { return }
        permissions.askAutomationIfNeeded(bundleID)
    }

    /// A Mac-wide key in a profile's own settings means something read or wrote it past `MacDefaults`.
    private func reportMacWideStrays() {
        let identity = AppIdentity.current
        guard identity.takesProfiles, !identity.profile.isDefault, let suite = identity.defaultsSuite else { return }
        let strays = MacDefaults.strays(in: UserDefaults.standard.persistentDomain(forName: suite) ?? [:])
        if !strays.isEmpty { Log.error("Settings: Mac-wide keys in this profile's settings: \(strays.joined(separator: ", "))") }
        // The rule that no test of the app target can reach: every Mac-wide key (`offUntil` and `usageStatsEnabled`
        // through `@AppStorage(store: MacDefaults.store)` among them) is read and written past the profile's swap.
        assert(strays.isEmpty, "Mac-wide keys in this profile's settings: \(strays)")
    }

    private func enableLaunchAtLoginOnce() {
        guard !AppIdentity.current.isPreview, !MacDefaults.store.bool(forKey: "didSetLoginItem") else { return }
        do {
            try SMAppService.mainApp.register()
            MacDefaults.store.set(true, forKey: "didSetLoginItem")
        } catch {
            Log.error("Launch at login failed: \(error)")
        }
    }

    func refreshUpcoming() {
        let calendar = calendar
        // A preview lists made-up calendars: a capture never shows the owner's accounts or calendar names.
        calendars = AppIdentity.current.isPreview ? OnboardingSample.calendars : macCalendar.calendars()
        if UserDefaults.standard.stringArray(forKey: "calendarIDs") == nil, !calendars.isEmpty {
            // The first time, read only the owner's own calendars, not shared or subscribed ones.
            chosenCalendars = CalendarInfo.defaults(calendars, ownerName: ownerName,
                                                    ownerEmail: UserDefaults.standard.string(forKey: "ownerEmail") ?? "")
            Log.info("Calendars: \(calendars.map { "\($0.title) [\($0.account)]\(chosenCalendars.contains($0.id) ? " *" : "")" }.joined(separator: "; "))")
            return
        }
        macCalendar.choose(UserDefaults.standard.stringArray(forKey: "calendarIDs").map(Set.init))
        Task {
            let now = Date()
            // One read for the lists, the calendar, the prep pages, and the recurring meetings.
            let answer = await calendar.read(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(Double(UpcomingMeeting.days) * 86_400))
            var events = answer.events
            var whole = answer.whole
            // Development hook: `--sample-upcoming` adds two events, since a preview build has no Calendar access.
            if CommandLine.arguments.contains("--sample-upcoming") {
                events += [CalendarEventInfo(title: "Alex / Sam", start: now.addingTimeInterval(1500), end: now.addingTimeInterval(3300),
                                             attendees: ["Alex Rivera", "Sam Carter"], text: "https://meet.google.com/abc-defg-hij", isAllDay: false),
                           CalendarEventInfo(title: "Tech Team Monthly Sync", start: now.addingTimeInterval(86_400), end: now.addingTimeInterval(90_000),
                                             attendees: ["Jordan Lee", "Casey Brooks", "Riley Chen"], text: "", isAllDay: false)]
            }
            // Development hook for screenshots: MOSSAD_UPCOMING=<file> shows only the made-up invites of that file.
            var sampled = CommandLine.arguments.contains("--sample-upcoming")
            if let sample = DevHooks.sampleInvites() {
                events = sample
                sampled = true
                whole = true
                DevHooks.samplePoints(self, events: sample)
            }
            calendarWhole = whole
            calendarEvents = events
            calendarRead = true
            // For Chat's and other AI apps' tools, which cannot read the calendar: the events as read, without their
            // notes (`CalendarSnapshot`). Never made-up invites.
            let access = CalendarSnapshot.Access(mac: .macCalendar, google: calendar.lastGoogleRead)
            let dir = paths.calendar, inert = !mode.does(.calendarSnapshot), read = events, made = sampled
            Task.detached(priority: .utility) {
                do { try CalendarSnapshot.write(read, access: access, saved: now, inert: inert, sampled: made, to: dir) }
                catch { Log.error("Saving the calendar for the tools failed: \(error)") }
            }
            // Development hook for screenshots: MOSSAD_UPCOMING_OPEN=<title> opens that invite's page.
            if DevHooks.preview, let title = ProcessInfo.processInfo.environment["MOSSAD_UPCOMING_OPEN"],
               let invite = calendarUpcoming.first(where: { $0.title == title }) {
                selectedMeetingID = invite.id
            }
        }
    }

    private func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = section.rawValue
            // No system toolbar: each page draws its own toolbar row, and the traffic lights sit in the sidebar card.
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: MainWindow().environmentObject(self).environmentObject(permissions).environmentObject(meetingFilter))
            // Without this, every view update re-measures the whole window to set its size limits.
            host.sizingOptions = []
            w.contentViewController = host
            w.setContentSize(NSSize(width: 1240, height: 820))
            w.contentMinSize = NSSize(width: Chrome.windowMinWidth, height: 600)
            occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] note in
                let visible = (note.object as? NSWindow)?.occlusionState.contains(.visible) == true
                Task { @MainActor in if self?.windowVisible != visible { self?.windowVisible = visible } }
            }
            // Development hooks for screenshots: MOSSAD_WINDOW_WIDTH and MOSSAD_WINDOW_HEIGHT (points) size a preview.
            let env = CommandLine.arguments.contains("--ui-preview") ? ProcessInfo.processInfo.environment : [:]
            let previewWidth = env["MOSSAD_WINDOW_WIDTH"].flatMap(Double.init)
            let previewHeight = env["MOSSAD_WINDOW_HEIGHT"].flatMap(Double.init)
            if previewWidth != nil || previewHeight != nil {
                w.setContentSize(NSSize(width: previewWidth ?? 1240, height: previewHeight ?? 820))
            }
            w.center()
            if previewWidth == nil, previewHeight == nil {
                w.setFrameAutosaveName("MossadMain")
                // A frame saved under the older, smaller minimum comes back as it was: widen it to the new one.
                if let content = w.contentView?.frame.size, content.width < Chrome.windowMinWidth {
                    w.setContentSize(NSSize(width: Chrome.windowMinWidth, height: content.height))
                }
            }
            window = w
            trafficLights = TrafficLights(window: w) { [weak self] in
                if self?.fullScreen != $0 { self?.fullScreen = $0 }
            }
        }
        refresh()
        // A preview for screenshots stays behind the owner's windows and never takes focus.
        if CommandLine.arguments.contains("--ui-preview") {
            window?.orderBack(nil)
            return
        }
        // A normal app: the window opens in its own space and never above another app's full-screen window.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}


/// The live transcript, published at most four times a second: AssemblyAI sends several partial results a second.
@MainActor
final class LiveTranscriptModel: ObservableObject {
    @Published private(set) var transcript = LiveTranscript()
    /// Worked out once per update: the echo filter compares every mic line with every call line.
    @Published private(set) var visibleLines: [LiveTranscript.Line] = []
    private var pending = LiveTranscript()
    private var echoMemo = LiveTranscript.EchoMemo()
    private var scheduled = false
    var fileURL: URL?
    /// One write at a time, in order, so an older copy never replaces a newer one.
    private let saves = DispatchQueue(label: "com.dwebber.mossad.live-save", qos: .utility)

    var snapshot: LiveTranscript { pending }

    /// "Hide sensitive numbers". A change during a call counts from the next line.
    var hidesNumbers: Bool {
        get { pending.hidesNumbers }
        set { pending.hidesNumbers = newValue }
    }

    func newSession() { pending.newSession() }

    /// A saved transcript, shown as is: for a preview's screenshots.
    func show(_ transcript: LiveTranscript) {
        pending = transcript
        echoMemo = LiveTranscript.EchoMemo()
        publish()
    }

    func setNames(_ names: [String: String]) {
        pending.names = names
        publish()
    }

    func apply(_ message: Data, source: Track, at time: TimeInterval, audioOffset: TimeInterval) {
        guard pending.apply(message, source: source, at: time, audioOffset: audioOffset) else { return }
        publish()
    }

    private var saveScheduled = false

    private func publish() {
        if !scheduled {
            scheduled = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                transcript = pending
                // The echo filter keeps its answers for the lines that are settled, so a pass costs the same at
                // the end of a long call as at its start.
                visibleLines = pending.visibleLines(memo: &echoMemo)
                scheduled = false
            }
        }
        // The file is for Chat and other AI apps, which can wait 2 s. It is written whole each time, so on a long
        // meeting four writes a second added up to about 1 MB/s.
        guard !saveScheduled, fileURL != nil else { return }
        saveScheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            saveScheduled = false
            save()
        }
    }

    /// Writes the file now, off the main actor.
    /// The recording's seconds now, saved with the lines, so current_call counts in the same seconds.
    var clock: (@MainActor () -> LiveTranscript.Clock?)?

    func save() {
        guard let url = fileURL else { return }
        var snapshot = pending
        snapshot.clock = clock?()
        saves.async { try? snapshot.save(to: url) }
    }

    /// Deletes the saved file after any save on its way, so nothing puts it back.
    func removeFile(_ url: URL) {
        saves.async { try? FileManager.default.removeItem(at: url) }
    }

    func reset() {
        pending.reset()
        transcript = pending
        visibleLines = []
        echoMemo = LiveTranscript.EchoMemo()
    }
}

/// Lets a live session's message handler read the session, which exists only after the handler is made.
private final class LiveSessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var value: LiveTranscriber?
    var session: LiveTranscriber? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
