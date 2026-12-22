import AppKit
import EventKit
import QuicklyKit

/// What's on the calendar, for "today" and "next meeting". Reading happens
/// away from the search field, and the rows fill in when it's done.
final class AgendaStore {
    static let shared = AgendaStore()

    var onChange: (() -> Void)?
    private var request: AgendaRequest?
    private var events: [HomeEvent]?
    private var readAt = Date.distantPast
    private var task: Task<Void, Never>?

    /// Forget what was read, so opening Quickly later never shows an old day.
    func reset() {
        task?.cancel()
        task = nil
        request = nil
        events = nil
    }

    func rows(for wanted: AgendaRequest, limit: Int) -> [LauncherRow] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return [LauncherRow(icon: .symbol("calendar"), title: "Allow Calendar Access", detail: "Quickly only reads events", action: .calendarAccess)]
        }
        if request != wanted {
            reset()
            request = wanted
        }
        if task == nil, events == nil || Date().timeIntervalSince(readAt) > 30 { read(wanted) }
        guard let events else { return [LauncherRow(icon: .symbol("calendar"), title: "Reading your calendar…", action: .note)] }
        let now = Date()
        var shown = events.filter { $0.end > now }
        if wanted == .next { shown = Array(shown.filter { !$0.isAllDay }.prefix(3)) }
        guard !shown.isEmpty else { return [LauncherRow(icon: .symbol("calendar"), title: wanted.emptyText, action: .note)] }
        return shown.prefix(limit).map { event in
            LauncherRow(icon: .symbol(event.meeting == nil ? "calendar" : "video.fill"), title: event.title,
                        detail: event.when(now: now, namesDay: wanted == .week || wanted == .next), action: .event(event))
        }
    }

    private func read(_ wanted: AgendaRequest) {
        task = Task { [weak self] in
            let found = await HomeStore.shared.feeds.agenda(wanted.range(now: Date()))
            guard let self, !Task.isCancelled else { return }
            events = found
            readAt = Date()
            task = nil
            onChange?()
        }
    }

    /// Asks macOS the first time. After a no, only System Settings can change it.
    func requestAccess(then allowed: @escaping () -> Void) {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return MacControl.openPrivacy("Calendars") }
        Task {
            NSApp.activate(ignoringOtherApps: true)
            if (try? await HomeStore.shared.feeds.requestAccess()) == true { allowed() }
        }
    }
}

extension HomeEvent {
    /// True from ten minutes before a call until it ends.
    func canJoin(now: Date = Date()) -> Bool {
        meeting != nil && !isAllDay && now >= start.addingTimeInterval(-600) && now < end
    }

    /// Joins the call if it's time for it. Otherwise shows the details.
    func open() {
        if canJoin() { join() } else {
            show()
            Usage.record(.eventOpened)
        }
    }

    func join() {
        guard let meeting else { return }
        NSWorkspace.shared.open(meeting)
        Usage.record(.meetingJoined)
    }

    func when(now: Date, namesDay: Bool) -> String {
        let calendar = Calendar.current
        var text: String
        if isAllDay { text = "All day" }
        else if start <= now { text = "Now, until " + end.formatted(date: .omitted, time: .shortened) }
        else if start.timeIntervalSince(now) < 3600 { text = "In \(max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))) min" }
        else { text = start.formatted(date: .omitted, time: .shortened) }
        if namesDay, start > now, !calendar.isDate(start, inSameDayAs: now) { text = start.formatted(.dateTime.weekday(.abbreviated)) + ", " + text }
        return canJoin(now: now) ? text + ", ↩ joins" : text
    }
}
