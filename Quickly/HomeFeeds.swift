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

    private static var window: NSWindow?
    func show() {
        Self.window?.close()
        let view = VStack(alignment: .leading, spacing: 14) {
            PageHeading(symbol: "calendar", title: title, subtitle: time)
            Label(calendar, systemImage: "calendar.circle")
            if !location.isEmpty { Label(location, systemImage: "mappin.and.ellipse").textSelection(.enabled) }
            HStack {
                if let link { Link("Open event link", destination: link) }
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
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw CocoaError(.fileReadNoPermission) }
            let store = calendar ?? EKEventStore()
            calendar = store
            let now = Date()
            let end = now.addingTimeInterval(Double(max(1, section.windowDays)) * 86400)
            let query = store.predicateForEvents(withStart: now, end: end, calendars: nil)
            return store.events(matching: query)
                .filter { $0.startDate >= now && $0.status != .canceled }
                .sorted { $0.startDate < $1.startDate }.prefix(100).map { event in
                    let time = event.startDate.formatted(date: .abbreviated, time: event.isAllDay ? .omitted : .shortened)
                    let link = event.url.flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil }
                    let detail = HomeEvent(title: event.title ?? "Untitled", time: time, calendar: event.calendar.title,
                                           location: event.location ?? "", link: link)
                    return .event("\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)", detail)
                }
        default: return []
        }
    }
}
