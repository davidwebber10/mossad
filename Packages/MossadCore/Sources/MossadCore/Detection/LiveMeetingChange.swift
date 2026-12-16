import Foundation

/// The call that records now shows another meeting since a sure mark: said on the live page and in the menu, so the
/// owner does not stop a recording that Mossad splits by itself after the call (`CutPlan`).
public struct LiveMeetingChange: Equatable, Sendable {
    public var since: Date
    /// The next meeting's title, from the calendar event that holds its link; nil when none does.
    public var title: String?
    /// The owner chose not to record the next meeting. A mark never asks the do-not-record gate and never ends a
    /// recording, so the owner is told.
    public var isExcluded: Bool

    public init(since: Date, title: String?, isExcluded: Bool = false) {
        self.since = since
        self.title = title
        self.isExcluded = isExcluded
    }

    /// What to show after a mark. One that is not sure changes nothing, and a return to the call's first meeting
    /// (`callLink`) takes the line away. A change in the first minute is no cut (`CutPlan`), so it says nothing.
    public static func after(_ current: LiveMeetingChange?, link: String?, platform: Platform, sure: Bool, at time: Date,
                             callLink: String?, callStart: Date, events: [CalendarEventInfo],
                             noRecord: NoRecordBook) -> LiveMeetingChange? {
        guard sure, let link else { return current }
        guard link != callLink, time.timeIntervalSince(callStart) >= ProcessingQueue.minimumCallDuration else { return nil }
        let event = CalendarMatcher.match(for: platform, meetingID: link, start: time, end: time.addingTimeInterval(1800), in: events)?.event
        let excluded = !noRecord.unreadable && noRecord.blocks(platform: platform, meetingID: link, at: time, events: events)
        return LiveMeetingChange(since: time, title: event?.title, isExcluded: excluded)
    }

    public func line(time: String) -> String {
        "Now in \(title.map { "“\($0)”" } ?? "another meeting"), since \(time). "
            + (isExcluded ? "You chose not to record it, but this recording goes on. Press Stop to end it."
                : "No need to stop: Mossad splits the two after the call.")
    }
}
