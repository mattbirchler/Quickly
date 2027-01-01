import Foundation
import QuicklyKit

/// Exchange rates from the European Central Bank, through frankfurter.dev.
/// Nothing is fetched until somebody types a conversion, and then it asks
/// for the whole table: the amount and the currencies stay on this Mac.
final class CurrencyStore {
    static let shared = CurrencyStore()

    nonisolated private struct Saved: Codable, Sendable {
        let rates: CurrencyRates
        let fetched: Date
    }

    /// Called when rates arrive, or when they couldn't be had.
    var onChange: (() -> Void)?
    private let file = AppDelegate.supportFolder.appendingPathComponent("rates.json")
    private var saved: Saved?
    private var isFetching = false
    private var lastFailure: Date?

    /// Reads the last rates off the main thread, so the first conversion doesn't touch the disk.
    func prepare() {
        let file = file
        Task {
            let found = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
            }.value
            if saved == nil { saved = found }
        }
    }

    func row(for request: CurrencyRequest) -> LauncherRow {
        refreshIfNeeded()
        if request.usesCrypto {
            refreshCoinsIfNeeded()
            if let rates = saved?.rates, let coins, let answer = rates.adding(dollarPrices: coins.prices).answer(for: request) {
                return LauncherRow(icon: .symbol("bitcoinsign.circle"), title: answer.display, detail: "Price from CoinGecko", action: .copy(answer.copyable))
            }
            return LauncherRow(icon: .symbol("bitcoinsign.circle"),
                               title: isFetching || isFetchingCoins ? "Getting prices…" : "Couldn’t get prices", action: .note)
        }
        if let rates = saved?.rates, let answer = rates.answer(for: request) {
            return LauncherRow(icon: .symbol("dollarsign.arrow.circlepath"), title: answer.display, detail: "Rate from " + Self.day(rates.date),
                               action: .copy(answer.copyable))
        }
        return LauncherRow(icon: .symbol("dollarsign.arrow.circlepath"),
                           title: isFetching ? "Getting exchange rates…" : "Couldn’t get exchange rates", action: .note)
    }

    // MARK: Coins

    /// Dollar prices of the coins, kept in memory: they move too fast to be worth saving.
    private var coins: (prices: [String: Double], fetched: Date)?
    private var isFetchingCoins = false
    private var lastCoinFailure: Date?

    /// Asks CoinGecko for every coin's price, only when a coin is typed. The amount stays on this Mac.
    private func refreshCoinsIfNeeded() {
        let names = CurrencyRequest.crypto
        guard !isFetchingCoins, coins.map({ Date().timeIntervalSince($0.fetched) > 120 }) ?? true,
              lastCoinFailure.map({ Date().timeIntervalSince($0) > 60 }) ?? true,
              let url = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=" + names.values.sorted().joined(separator: ",") + "&vs_currencies=usd")
        else { return }
        isFetchingCoins = true
        Task {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            if let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
               let table = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
                var prices: [String: Double] = [:]
                for (code, name) in names { prices[code] = table[name]?["usd"] }
                if prices.isEmpty { lastCoinFailure = Date() } else { coins = (prices, Date()); lastCoinFailure = nil }
            } else {
                lastCoinFailure = Date()
            }
            isFetchingCoins = false
            onChange?()
        }
    }

    private static func day(_ text: String) -> String {
        guard let date = try? Date(text, strategy: .iso8601.year().month().day()) else { return text }
        // The text names a day, not a moment, so it's read and written in the same time zone.
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = .gmt
        return date.formatted(style)
    }

    /// The bank publishes once a working day, so twice a day is plenty.
    private func refreshIfNeeded() {
        guard !isFetching, saved.map({ Date().timeIntervalSince($0.fetched) > 12 * 3600 }) ?? true,
              lastFailure.map({ Date().timeIntervalSince($0) > 60 }) ?? true,
              let url = URL(string: "https://api.frankfurter.dev/v1/latest?base=USD") else { return }
        isFetching = true
        Task {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            if let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
               let rates = try? JSONDecoder().decode(CurrencyRates.self, from: data), !rates.rates.isEmpty {
                let fresh = Saved(rates: rates, fetched: Date())
                saved = fresh
                lastFailure = nil
                try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
            } else {
                lastFailure = Date()
            }
            isFetching = false
            onChange?()
        }
    }
}
