import Foundation

/// Answers about clocks and calendars: "3pm London", "time in Tokyo",
/// "days until March 1", "45 days from today". Worked out here, with no
/// network. Anything it doesn't fully understand gives nil.
public enum TimeAnswer {
    public static func answer(for input: String, now: Date = Date(), home: TimeZone = .current, locale: Locale = .current) -> Calculator.Answer? {
        let text = input.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?."))
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
        guard text.count >= 5, text.count <= 80, text.contains(" ") || text.first?.isNumber == true else { return nil }
        return moment(text, now: now, home: home, locale: locale) ?? clock(text, now: now, home: home, locale: locale)
            ?? date(text, now: now, home: home, locale: locale)
    }

    // MARK: Right now

    /// "what time is it", "todays date", "week number", "unix time", and a Unix time read back as a date.
    /// Always more than one word, so "time" still finds Time Machine.
    private static func moment(_ text: String, now: Date, home: TimeZone, locale: Locale) -> Calculator.Answer? {
        func show(_ date: Date, day: DateFormatter.Style, time: DateFormatter.Style) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = home
            formatter.dateStyle = day
            formatter.timeStyle = time
            return formatter.string(from: date)
        }
        switch text {
        case "what time is it", "what time is it now", "what time is it right now", "whats the time", "what is the time", "current time", "time now",
             "the time", "time right now":
            let time = show(now, day: .none, time: .short)
            return .init(display: time + ", " + show(now, day: .full, time: .none), copyable: time)
        case "whats the date", "what is the date", "todays date", "the date", "current date", "what day is it", "what day is it today",
             "whats today", "what is today", "whats todays date", "what is todays date", "date today":
            let day = show(now, day: .full, time: .none)
            return .init(display: day, copyable: day)
        case "week number", "what week is it", "current week", "week of the year", "what week number is it", "whats the week number", "iso week":
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = home
            let week = calendar.component(.weekOfYear, from: now)
            return .init(display: "Week \(week) of \(calendar.component(.yearForWeekOfYear, from: now))", copyable: String(week))
        case "unix time", "unix timestamp", "epoch time", "current timestamp", "timestamp now", "unix time now", "current unix time", "unix epoch":
            let seconds = String(Int(now.timeIntervalSince1970))
            return .init(display: seconds, copyable: seconds)
        default: break
        }
        // Seconds or milliseconds since 1970, for any time from 2001 to 2100.
        if let match = text.wholeMatch(of: /(\d{10})(\d{3})?/), let seconds = Double(match.1), (1_000_000_000...4_102_444_800).contains(seconds) {
            let shown = show(Date(timeIntervalSince1970: seconds), day: .full, time: .short)
            return .init(display: shown, copyable: shown)
        }
        return nil
    }

    // MARK: Time zones

    private struct Place {
        let zone: TimeZone
        /// "in London", "in EST" or "here".
        let label: String
    }

    private static let zones: [String: (zone: TimeZone, name: String)] = {
        var found: [String: (TimeZone, String)] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers {
            guard id.contains("/"), let zone = TimeZone(identifier: id), let last = id.split(separator: "/").last else { continue }
            let name = last.replacingOccurrences(of: "_", with: " ")
            found[name.lowercased()] = (zone, name)
        }
        let more: [(String, [String])] = [
            ("America/Los_Angeles", ["San Francisco", "SF", "LA", "Bay Area", "Vegas", "Seattle", "San Diego", "Portland", "Las Vegas", "Cupertino", "California"]),
            ("America/New_York", ["New York City", "NYC", "Philly", "Boston", "Washington", "DC", "Miami", "Atlanta", "Philadelphia", "Orlando"]),
            ("America/Chicago", ["Austin", "Dallas", "Houston", "Minneapolis", "Nashville", "New Orleans", "Milwaukee", "Texas"]),
            ("America/Denver", ["Salt Lake City", "Boulder", "Colorado"]), ("America/Toronto", ["Ottawa", "Montreal"]),
            ("America/Edmonton", ["Calgary"]), ("Pacific/Honolulu", ["Hawaii"]), ("America/Sao_Paulo", ["Rio de Janeiro", "Brazil"]),
            ("Europe/London", ["UK", "England", "Edinburgh", "Manchester"]), ("Europe/Paris", ["France"]), ("Europe/Rome", ["Milan", "Italy"]),
            ("Europe/Berlin", ["Munich", "Hamburg", "Frankfurt", "Germany"]), ("Europe/Madrid", ["Barcelona", "Spain"]),
            ("Europe/Zurich", ["Geneva", "Switzerland"]), ("Europe/Kyiv", ["Ukraine"]), ("Europe/Dublin", ["Ireland"]),
            ("Asia/Shanghai", ["Beijing", "Shenzhen", "China"]), ("Asia/Kolkata", ["Mumbai", "Delhi", "New Delhi", "Bangalore", "Bengaluru", "Chennai", "India"]),
            ("Asia/Tokyo", ["Osaka", "Kyoto", "Japan"]), ("Asia/Seoul", ["Korea", "South Korea"]), ("Asia/Dubai", ["Abu Dhabi", "UAE"]),
            ("Asia/Jerusalem", ["Tel Aviv", "Israel"]), ("Asia/Ho_Chi_Minh", ["Hanoi", "Vietnam"]), ("Africa/Johannesburg", ["Cape Town", "South Africa"]),
            ("Pacific/Auckland", ["Wellington", "New Zealand"]),
            // What people mean by EST in July is the time in New York.
            ("America/New_York", ["ET", "EST", "EDT", "Eastern"]), ("America/Chicago", ["CT", "CST", "CDT", "Central"]),
            ("America/Denver", ["MT", "MST", "MDT", "Mountain"]), ("America/Los_Angeles", ["PT", "PST", "PDT", "Pacific"]),
            ("GMT", ["UTC", "GMT", "Zulu"]), ("Europe/London", ["BST"]), ("Europe/Paris", ["CET", "CEST"]), ("Asia/Kolkata", ["IST"]),
            ("Asia/Tokyo", ["JST"]), ("Australia/Sydney", ["AEST", "AEDT"]),
        ]
        for (id, names) in more {
            guard let zone = TimeZone(identifier: id) else { continue }
            for name in names { found[name.lowercased()] = (zone, name) }
        }
        return found
    }()

    private static func place(_ text: String, home: TimeZone) -> Place? {
        var name = text.trimmingCharacters(in: .whitespaces)
        if ["here", "local", "local time", "my time"].contains(name) { return Place(zone: home, label: "here") }
        if name.hasSuffix(" time") { name = String(name.dropLast(5)) }
        return zones[name].map { Place(zone: $0.zone, label: "in " + $0.name) }
    }

    nonisolated(unsafe) private static let timePattern = /^(?:(\d{1,2})(?::(\d{2}))?\s*(am|pm)?|(noon|midnight))(?:\s+(.+))?$/
    nonisolated(unsafe) private static let nowPattern = /^(?:(?:what|whats|current|the|is|it|time|now|right)\s+)*(?:time|now)(?:\s+is\s+it)?(?:\s+right\s+now)?\s+in\s+(.+)$/

    private static func clock(_ text: String, now: Date, home: TimeZone, locale: Locale) -> Calculator.Answer? {
        func show(_ date: Date, _ zone: TimeZone) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = zone
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }
        /// "", ", tomorrow" or ", yesterday", counted from the day it is on the other clock.
        func day(_ date: Date, in zone: TimeZone, from other: TimeZone) -> String {
            var here = Calendar(identifier: .gregorian), there = here
            here.timeZone = other
            there.timeZone = zone
            let a = here.dateComponents([.year, .month, .day], from: date), b = there.dateComponents([.year, .month, .day], from: date)
            guard let first = here.date(from: a), let second = here.date(from: b), a != b else { return "" }
            return second > first ? " tomorrow" : " yesterday"
        }
        var target: Place?
        if let match = text.wholeMatch(of: nowPattern) { target = place(String(match.1), home: home) }
        else if text.hasSuffix(" time"), text.first?.isNumber != true { target = place(text, home: home) }
        if let target {
            let time = show(now, target.zone)
            return .init(display: "\(time)\(day(now, in: target.zone, from: home)) \(target.label)", copyable: time)
        }
        guard let match = text.wholeMatch(of: timePattern) else { return nil }
        var hour: Int, minute = 0
        if let word = match.4 {
            hour = word == "noon" ? 12 : 0
        } else {
            guard let digits = match.1, let number = Int(digits), match.2 != nil || match.3 != nil else { return nil }
            hour = number
            minute = match.2.flatMap { Int($0) } ?? 0
            if let half = match.3 {
                guard (1...12).contains(hour) else { return nil }
                hour = hour % 12 + (half == "pm" ? 12 : 0)
            }
        }
        guard hour < 24, minute < 60, let rest = match.5.map(String.init) else { return nil }
        // "3pm in London" is 3pm here, read off a clock in London, the way
        // "5 km in mi" works. "3pm London" is 3pm there.
        var from = Place(zone: home, label: "here"), to = from
        if let word = rest.firstMatch(of: /(?:^|\s)(?:in|to)\s+/) {
            let before = String(rest[..<word.range.lowerBound])
            if !before.isEmpty {
                guard let named = place(before, home: home) else { return nil }
                from = named
            }
            guard let named = place(String(rest[word.range.upperBound...]), home: home) else { return nil }
            to = named
        } else {
            guard let named = place(rest, home: home) else { return nil }
            from = named
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = from.zone
        guard let moment = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) else { return nil }
        let time = show(moment, to.zone)
        return .init(display: "\(time)\(day(moment, in: to.zone, from: from.zone)) \(to.label), when it’s \(show(moment, from.zone)) \(from.label)", copyable: time)
    }

    // MARK: Dates

    private enum Lean { case ahead, back }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let holidays: [String: (month: Int, day: Int)] = [
        "christmas": (12, 25), "christmas day": (12, 25), "christmas eve": (12, 24), "new year": (1, 1), "new years": (1, 1), "new years day": (1, 1),
        "new years eve": (12, 31), "halloween": (10, 31), "valentines day": (2, 14),
    ]

    nonisolated(unsafe) private static let spanPattern = /^(?:how many )?(day|week|month|year)s? (?:are there |is it |has it been )?(until|till|til|to|since|between) (.+)$/
    nonisolated(unsafe) private static let shiftPattern = /^(?:(in) )?(\d{1,5}|a|an|one) (day|week|month|year)s?(?: (ago)| (from|after|before) (.+))?$/
    nonisolated(unsafe) private static let sumPattern = /^(.+?) ?(\+|-|plus|minus) ?(\d{1,5}) (day|week|month|year)s?$/
    nonisolated(unsafe) private static let dayPattern = /^(?:when is|whens|what day is|what day was) (.+)$/

    private static func date(_ text: String, now: Date, home: TimeZone, locale: Locale) -> Calculator.Answer? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = home
        let today = calendar.startOfDay(for: now)
        func show(_ date: Date) -> Calculator.Answer {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = home
            formatter.dateStyle = .full
            let text = formatter.string(from: date)
            return .init(display: text, copyable: text)
        }
        func unit(_ name: Substring) -> Calendar.Component {
            switch name {
            case "week": .weekOfYear
            case "month": .month
            case "year": .year
            default: .day
            }
        }
        if let match = text.wholeMatch(of: spanPattern) {
            let words = String(match.3)
            let start: Date, end: Date
            switch match.2 {
            case "between":
                let sides = words.components(separatedBy: " and ")
                guard sides.count == 2, let first = day(sides[0], from: today, .ahead, calendar),
                      let second = day(sides[1], from: first, .ahead, calendar) else { return nil }
                (start, end) = (min(first, second), max(first, second))
            case "since":
                guard let date = day(words, from: today, .back, calendar), date <= today else { return nil }
                (start, end) = (date, today)
            default:
                guard let date = day(words, from: today, .ahead, calendar), date >= today else { return nil }
                (start, end) = (today, date)
            }
            return span(match.1, from: start, to: end, calendar)
        }
        if let match = text.wholeMatch(of: shiftPattern) {
            guard match.1 != nil || match.4 != nil || match.5 != nil else { return nil }
            var count = Int(match.2) ?? 1
            var start = today
            if match.4 != nil { count = -count }
            if let words = match.6 {
                guard match.1 == nil, let date = words == "now" ? today : day(String(words), from: today, .ahead, calendar) else { return nil }
                start = date
                if match.5 == "before" { count = -count }
            }
            return calendar.date(byAdding: unit(match.3), value: count, to: start).map(show)
        }
        // "march 1 + 90 days", "today plus 3 weeks", "christmas - 10 days".
        if let match = text.wholeMatch(of: sumPattern), let start = day(String(match.1), from: today, .ahead, calendar), let count = Int(match.3) {
            return calendar.date(byAdding: unit(match.4), value: ["-", "minus"].contains(match.2) ? -count : count, to: start).map(show)
        }
        if let match = text.wholeMatch(of: dayPattern) { return day(String(match.1), from: today, .ahead, calendar).map(show) }
        return nil
    }

    private static func span(_ unit: Substring, from start: Date, to end: Date, _ calendar: Calendar) -> Calculator.Answer? {
        func count(_ number: Int, _ name: String) -> String { "\(number.formatted(.number.locale(Locale(identifier: "en_US")))) \(name)\(number == 1 ? "" : "s")" }
        guard let days = calendar.dateComponents([.day], from: start, to: end).day else { return nil }
        let whole: Int, left: Int
        switch unit {
        case "day": return .init(display: count(days, "day"), copyable: String(days))
        case "week": (whole, left) = (days / 7, days % 7)
        case "month":
            let parts = calendar.dateComponents([.month, .day], from: start, to: end)
            (whole, left) = (parts.month ?? 0, parts.day ?? 0)
        default:
            let parts = calendar.dateComponents([.year, .day], from: start, to: end)
            (whole, left) = (parts.year ?? 0, parts.day ?? 0)
        }
        let text = count(whole, String(unit)) + (left == 0 ? "" : ", " + count(left, "day"))
        return .init(display: text, copyable: text)
    }

    /// Reads one date. Without a year it's the next one, or the last one
    /// when leaning back.
    private static func day(_ words: String, from start: Date, _ lean: Lean, _ calendar: Calendar) -> Date? {
        let text = words.replacingOccurrences(of: ",", with: " ").split(separator: " ").filter { $0 != "the" && $0 != "of" }.joined(separator: " ")
        switch text {
        case "today": return start
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: start)
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: start)
        default: break
        }
        if let index = weekdays.firstIndex(of: text) {
            let gap = index + 1 - calendar.component(.weekday, from: start)
            let step = lean == .ahead ? (gap + 6) % 7 + 1 : -((6 - gap) % 7 + 1)
            return calendar.date(byAdding: .day, value: step, to: start)
        }
        if let match = text.wholeMatch(of: /(\d{4})-(\d{1,2})-(\d{1,2})/) {
            return exact(Int(match.1), Int(match.2), Int(match.3), calendar)
        }
        var month: Int?, dayOfMonth: Int?, year: Int?
        if let holiday = holidays[text] { (month, dayOfMonth) = (holiday.month, holiday.day) }
        else {
            let parts = text.split(separator: " ").map(String.init)
            guard (2...3).contains(parts.count) else { return nil }
            func named(_ word: String) -> Int? {
                guard word.count >= 3 else { return nil }
                return (word == "sept" ? 8 : months.firstIndex { $0 == word || $0.prefix(3) == word }).map { $0 + 1 }
            }
            func numbered(_ word: String) -> Int? {
                var word = word
                if ["st", "nd", "rd", "th"].contains(where: word.hasSuffix) { word.removeLast(2) }
                return Int(word)
            }
            if let first = named(parts[0]) { (month, dayOfMonth) = (first, numbered(parts[1])) }
            else { (month, dayOfMonth) = (named(parts[1]), numbered(parts[0])) }
            if parts.count == 3 {
                guard parts[2].count == 4, let number = Int(parts[2]) else { return nil }
                year = number
            }
        }
        guard let month, let dayOfMonth else { return nil }
        if let year { return exact(year, month, dayOfMonth, calendar) }
        // Far enough either way to reach the next February 29.
        let thisYear = calendar.component(.year, from: start)
        for step in 0...8 {
            guard let date = exact(lean == .ahead ? thisYear + step : thisYear - step, month, dayOfMonth, calendar) else { continue }
            if lean == .ahead ? date >= start : date <= start { return date }
        }
        return nil
    }

    /// Nil for February 30, where Calendar would roll over into March.
    private static func exact(_ year: Int?, _ month: Int?, _ day: Int?, _ calendar: Calendar) -> Date? {
        let parts = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: parts), calendar.dateComponents([.year, .month, .day], from: date) == parts else { return nil }
        return date
    }
}
