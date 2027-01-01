import Foundation
import Testing
@testable import QuicklyKit

struct InstantAnswerTests {
    private let chicago = TimeZone(identifier: "America/Chicago")!
    private let locale = Locale(identifier: "en_US")
    /// Tuesday, December 22, 2026, 9:00 AM in Chicago.
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T15:00:00Z")!

    private func ask(_ text: String) -> String? {
        TimeAnswer.answer(for: text, now: now, home: chicago, locale: locale)?.display.replacingOccurrences(of: "\u{202f}", with: " ")
    }

    @Test func clocks() {
        #expect(ask("time in tokyo") == "12:00 AM tomorrow in Tokyo")
        #expect(ask("what time is it in London?") == "3:00 PM in London")
        #expect(ask("tokyo time") == "12:00 AM tomorrow in Tokyo")
        #expect(ask("3pm London") == "9:00 AM here, when it’s 3:00 PM in London")
        #expect(ask("3pm in London") == "9:00 PM in London, when it’s 3:00 PM here")
        #expect(ask("3:30 pm est to pst") == "12:30 PM in PST, when it’s 3:30 PM in EST")
        #expect(ask("15:00 utc") == "9:00 AM here, when it’s 3:00 PM in UTC")
        #expect(ask("noon in new york") == "1:00 PM in New York, when it’s 12:00 PM here")
        #expect(ask("9am tokyo") == "6:00 PM yesterday here, when it’s 9:00 AM in Tokyo")
    }

    @Test func rightNow() {
        #expect(ask("what time is it?") == "9:00 AM, Tuesday, December 22, 2026")
        #expect(ask("today's date") == "Tuesday, December 22, 2026")
        #expect(ask("week number") == "Week 52 of 2026")
        #expect(ask("unix time") == "1797951600")
        #expect(ask("1735689600") == "Tuesday, December 31, 2024 at 6:00 PM")
        #expect(ask("1735689600000") == "Tuesday, December 31, 2024 at 6:00 PM")
        #expect(ask("time in sf") == "7:00 AM in SF")
        #expect(ask("5551234567") == nil)
        #expect(ask("12345") == nil)
    }

    @Test func dateSums() {
        #expect(ask("march 1 + 90 days") == "Sunday, May 30, 2027")
        #expect(ask("today plus 3 weeks") == "Tuesday, January 12, 2027")
        #expect(ask("christmas - 10 days") == "Tuesday, December 15, 2026")
        #expect(ask("safari + 3 days") == nil)
    }

    @Test func dates() {
        #expect(ask("days until march 1") == "69 days")
        #expect(ask("how many days until christmas") == "3 days")
        #expect(ask("weeks until March 1st") == "9 weeks, 6 days")
        #expect(ask("days since dec 1") == "21 days")
        #expect(ask("days since jan 1, 2026") == "355 days")
        #expect(ask("days between march 1 and march 31") == "30 days")
        #expect(ask("45 days from today") == "Friday, February 5, 2027")
        #expect(ask("in 2 weeks") == "Tuesday, January 5, 2027")
        #expect(ask("10 days ago") == "Saturday, December 12, 2026")
        #expect(ask("2 weeks before march 1") == "Monday, February 15, 2027")
        #expect(ask("days until friday") == "3 days")
        #expect(ask("days until tuesday") == "7 days")
        #expect(ask("days since tuesday") == "7 days")
        #expect(ask("days since monday") == "1 day")
        #expect(ask("what day is july 4") == "Sunday, July 4, 2027")
        #expect(ask("days until feb 29") == "434 days")
    }

    @Test func everythingElseIsLeftAlone() {
        for text in ["screen time", "3 london", "25:00 utc", "13pm london", "days until feb 30", "days until the launch", "weeks to days", "3 days",
                     "3pm nowhere", "time in a bottle", "timer 10 minutes", "sleep in 20 minutes", "in 20 minutes", "1:30", "one password", "days"] {
            #expect(ask(text) == nil, "\(text)")
        }
    }

    // MARK: Currency

    private func money(_ text: String, local: String = "USD") -> String? {
        CurrencyRequest(text, local: local).map { "\(Calculator.format($0.amount, grouping: false)) \($0.from) \($0.to)" }
    }

    @Test func moneyIsRead() {
        #expect(money("20 usd in eur") == "20 USD EUR")
        #expect(money("$20 in euros") == "20 USD EUR")
        #expect(money("€1,250.50 to usd") == "1250.5 EUR USD")
        #expect(money("100 yen in dollars") == "100 JPY USD")
        #expect(money("20 pounds in usd") == "20 GBP USD")
        #expect(money("20 eur") == "20 EUR USD")
        #expect(money("€20") == "20 EUR USD")
        #expect(money("$20 in eur", local: "CAD") == "20 CAD EUR")
    }

    @Test func otherAmountsAreNotMoney() {
        for text in ["$20", "20 usd", "5 pounds", "20 try", "5 km in mi", "20 pounds in kg", "20", "20 usd in apples", "eur", "2 windows to right"] {
            #expect(money(text) == nil, "\(text)")
        }
    }

    @Test func ratesConvertThroughTheBase() {
        let coins = CurrencyRates(base: "USD", date: "2026-12-21", rates: ["EUR": 0.9]).adding(dollarPrices: ["BTC": 50000, "ETH": 2000, "BAD": 0])
        #expect(coins.rates["BAD"] == nil)
        func coin(_ text: String) -> String? { CurrencyRequest(text, local: "USD").flatMap { coins.answer(for: $0, locale: Locale(identifier: "en_US"))?.copyable } }
        #expect(coin("1 btc") == "50000.00")
        #expect(coin("2 bitcoin in eur") == "90000.00")
        #expect(coin("100 usd in btc") == "0.00200000")
        #expect(coin("1 btc in eth") == "25.0000")
        #expect(CurrencyRequest("1 eth in usd", local: "USD")?.usesCrypto == true)
        #expect(CurrencyRequest("1 eur in usd", local: "USD")?.usesCrypto == false)
        #expect(CurrencyRates(base: "EUR", date: "x", rates: [:]).adding(dollarPrices: ["BTC": 5]).rates.isEmpty)
        let rates = CurrencyRates(base: "USD", date: "2026-12-21", rates: ["EUR": 0.9, "GBP": 0.75, "JPY": 160])
        func convert(_ text: String) -> Calculator.Answer? { CurrencyRequest(text, local: "USD").flatMap { rates.answer(for: $0, locale: locale) } }
        #expect(convert("20 usd in eur") == .init(display: "€18.00", copyable: "18.00"))
        #expect(convert("9 eur in gbp") == .init(display: "£7.50", copyable: "7.50"))
        #expect(convert("$10 in yen") == .init(display: "¥1,600", copyable: "1600"))
        #expect(convert("1 jpy in usd")?.copyable == "0.0063")
        #expect(convert("20 usd in cad") == nil)
    }
}
