import Foundation
import Testing
@testable import QuicklyKit

struct AgendaTests {
    @Test func onlyWholeRequestsCount() {
        #expect(AgendaRequest("Today") == .today)
        #expect(AgendaRequest("next  meeting") == .next)
        #expect(AgendaRequest("tomorrow") == .tomorrow)
        for text in ["", "toda", "calendar", "today show", "days until tomorrow"] { #expect(AgendaRequest(text) == nil, "\(text)") }
    }

    @Test func rangesFollowTheDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        // 11 PM on the night the clocks go back, so the day is 25 hours long.
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23))!
        let sunday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        #expect(AgendaRequest.today.range(now: now, calendar: calendar) == now..<sunday)
        #expect(AgendaRequest.tomorrow.range(now: now, calendar: calendar) == sunday..<monday)
        #expect(monday.timeIntervalSince(sunday) == 25 * 3600)
    }

    @Test func findsTheCall() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Agenda: https://example.com/doc\nJoin <https://us02web.zoom.us/j/123?pwd=abc>."])?.absoluteString
            == "https://us02web.zoom.us/j/123?pwd=abc")
        #expect(MeetingLink.find(in: ["https://meet.google.com/abc-defg-hij"])?.host == "meet.google.com")
        #expect(MeetingLink.find(in: ["https://teams.microsoft.com/l/meetup-join/19%3ameeting"]) != nil)
    }

    @Test func otherLinksAreNotCalls() {
        for text in ["http://zoom.us/j/1", "https://zoom.us.evil.com/j/1", "https://notzoom.us/j/1", "https://zoom.us/pricing", "https://meet.google.com/",
                     "https://zoom.us@evil.com/j/1", "https://user@zoom.us/j/1", "zoommtg://zoom.us/join"] {
            #expect(MeetingLink.find(in: [text]) == nil, "\(text)")
        }
    }
}
