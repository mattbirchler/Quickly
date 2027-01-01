import AppKit
import EventKit
import QuicklyKit
import SwiftUI

struct HomeEvent: Sendable {
    let title: String
    let time: String
    let calendar: String
    let location: String
    let link: URL?
    let start: Date
    let end: Date
    let isAllDay: Bool
    /// The video call, when it's with a service Quickly knows.
    let meeting: URL?

    private static var window: NSWindow?
    func show() {
        Self.window?.close()
        let view = VStack(alignment: .leading, spacing: 14) {
            PageHeading(symbol: "calendar", title: title, subtitle: time)
            Label(calendar, systemImage: "calendar.circle")
            if !location.isEmpty { Label(location, systemImage: "mappin.and.ellipse").textSelection(.enabled) }
            HStack {
                if meeting != nil {
                    Button("Join Meeting") { Self.window?.close(); join() }.buttonStyle(ActionStyle(kind: .primary))
                }
                if let link, link != meeting { Link("Open event link", destination: link) }
                Spacer()
                Button("Open Calendar") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
                Button("Done") { Self.window?.close() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 440).quicklyWindow()
        let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
        panel.title = "Event details"
        panel.isReleasedWhenClosed = false
        panel.center()
        Self.window = panel
        panel.showInFront()
    }
}

/// Perform directory scans, SQLite reads and EventKit queries away from the
/// search field. Only value types cross back to the UI.
actor HomeFeeds {
    nonisolated enum Item: Sendable {
        case file(HomeDocument)
        case website(HomeWebsite)
        case event(String, HomeEvent)
    }

    private var calendar: EKEventStore?

    func requestAccess() async throws -> Bool {
        let store = EKEventStore()
        let allowed = try await store.requestFullAccessToEvents()
        if allowed { calendar = store }
        return allowed
    }

    func load(_ section: LauncherHome.Section) throws -> [Item] {
        switch section.id {
        case .files:
            guard let folder = section.folder else { return [] }
            return try HomeDocument.recent(in: URL(fileURLWithPath: folder), extensions: section.extensions ?? "",
                                           days: section.windowDays).prefix(256).map(Item.file)
        case .sites:
            guard let path = section.browserFile else { return [] }
            return try HomeWebsite.recent(in: URL(fileURLWithPath: path)).map(Item.website)
        case .events:
            if DebugCommands.forScreenshots { return Self.sampleEvents() }
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw CocoaError(.fileReadNoPermission) }
            let store = calendar ?? EKEventStore()
            calendar = store
            let now = Date()
            let end = now.addingTimeInterval(Double(max(1, section.windowDays)) * 86400)
            let query = store.predicateForEvents(withStart: now, end: end, calendars: nil)
            return store.events(matching: query)
                .filter { $0.startDate >= now && $0.status != .canceled }
                .sorted { $0.startDate < $1.startDate }.prefix(100).map { event in
                    .event("\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)", Self.detail(event))
                }
        default: return []
        }
    }

    /// Made-up events for screenshots, so nobody's calendar ends up in one.
    private static func sampleEvents() -> [Item] {
        // Tomorrow from 9 in the morning, so the times always read like a workday.
        let morning = Calendar.current.startOfDay(for: Date()).addingTimeInterval(33 * 3600)
        let hour = morning
        let plans: [(String, Double, Double, String)] = [
            ("Design review", 0, 0.5, "Work"), ("Lunch with Sam", 3, 1, "Personal"), ("Record the podcast", 5, 1.5, "Work"),
            ("Dentist", 7.5, 1, "Personal"), ("Team standup", 24, 0.25, "Work"), ("Flight to Chicago", 30, 2.5, "Travel"),
        ]
        return plans.enumerated().map { index, plan in
            let start = hour.addingTimeInterval(plan.1 * 3600), end = start.addingTimeInterval(plan.2 * 3600)
            let time = start.formatted(date: .abbreviated, time: .shortened)
            return .event("sample-\(index)", HomeEvent(title: plan.0, time: time, calendar: plan.3, location: "", link: nil,
                                                       start: start, end: end, isAllDay: false, meeting: nil))
        }
    }

    /// Everything that touches the range, what's under way included. Timed
    /// events come first, since all-day ones have no moment to be ready for.
    func agenda(_ range: Range<Date>) -> [HomeEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = calendar ?? EKEventStore()
        calendar = store
        let query = store.predicateForEvents(withStart: range.lowerBound, end: range.upperBound, calendars: nil)
        return store.events(matching: query)
            .filter { event in
                event.status != .canceled && event.startDate < range.upperBound
                    && !(event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false)
            }
            .sorted { ($0.isAllDay ? 1 : 0, $0.startDate) < ($1.isAllDay ? 1 : 0, $1.startDate) }
            .prefix(100).map(Self.detail)
    }

    private static func detail(_ event: EKEvent) -> HomeEvent {
        HomeEvent(title: event.title ?? "Untitled",
                  time: event.startDate.formatted(date: .abbreviated, time: event.isAllDay ? .omitted : .shortened),
                  calendar: event.calendar.title, location: event.location ?? "",
                  link: event.url.flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil },
                  start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                  meeting: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
    }
}
