import Foundation

/// Words that ask what's on the calendar.
public enum AgendaRequest: Equatable, Sendable {
    case today, tomorrow, week, next

    public init?(_ query: String) {
        switch query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") {
        case "today", "my day", "agenda", "schedule", "events", "events today", "meetings", "meetings today": self = .today
        case "tomorrow", "events tomorrow", "meetings tomorrow": self = .tomorrow
        case "this week", "week", "events this week", "meetings this week": self = .week
        case "next meeting", "next event", "up next", "join", "join meeting", "join call": self = .next
        default: return nil
        }
    }

    /// The stretch of time to read. It starts at `now` for anything that includes today, so what's over is left out.
    public func range(now: Date, calendar: Calendar = .current) -> Range<Date> {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        func after(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: midnight) ?? midnight }
        switch self {
        case .today: return now..<midnight
        case .tomorrow: return midnight..<after(1)
        case .week, .next: return now..<after(6)
        }
    }

    public var emptyText: String {
        switch self {
        case .today: "Nothing else on your calendar today"
        case .tomorrow: "Nothing on your calendar tomorrow"
        case .week, .next: "Nothing on your calendar this week"
        }
    }
}

/// Finds the video call in an event. Only known services count: an
/// invitation can come from anyone, and a link in its notes could go anywhere.
public enum MeetingLink {
    private static let services: [(host: String, paths: [String])] = [
        ("zoom.us", ["/j/", "/my/", "/w/", "/s/"]), ("zoomgov.com", ["/j/"]), ("meet.google.com", ["/"]),
        ("teams.microsoft.com", ["/l/meetup-join/", "/meet/"]), ("teams.live.com", ["/meet/"]), ("webex.com", ["/"]),
        ("facetime.apple.com", ["/join"]), ("whereby.com", ["/"]), ("app.slack.com", ["/huddle/"]),
    ]

    public static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, let host = url.host?.lowercased(), url.path.count > 1 else { return false }
        return services.contains { service in
            (host == service.host || host.hasSuffix("." + service.host)) && service.paths.contains { url.path.hasPrefix($0) }
        }
    }

    /// The first meeting link, looking through the texts in order.
    public static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap(\.self) {
            for match in text.matches(of: /https:\/\/[^\s<>"'\\]+/) {
                let trimmed = String(match.0).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]}>"))
                if let url = URL(string: trimmed), isMeeting(url) { return url }
            }
        }
        return nil
    }
}
