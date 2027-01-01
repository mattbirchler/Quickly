import Foundation

/// "20 usd in eur", "$20 in euros" or "20 eur": an amount, and the two
/// currencies. Reading it needs no rates and no network.
public struct CurrencyRequest: Equatable, Sendable {
    public let amount: Double
    public let from: String
    public let to: String

    /// The ones the European Central Bank publishes a rate for.
    public static let supported: Set<String> = [
        "AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD", "HUF", "IDR", "ILS", "INR", "ISK", "JPY", "KRW",
        "MXN", "MYR", "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
        "BTC", "ETH",
    ]
    /// Not from the bank: these have a price in dollars from CoinGecko, by the name it knows each by.
    public static let crypto: [String: String] = ["BTC": "bitcoin", "ETH": "ethereum"]
    public var usesCrypto: Bool { Self.crypto[from] != nil || Self.crypto[to] != nil }

    private static let names: [String: String] = [
        "bitcoin": "BTC", "bitcoins": "BTC", "ethereum": "ETH", "ether": "ETH",
        "euro": "EUR", "euros": "EUR", "pounds": "GBP", "pound": "GBP", "quid": "GBP", "sterling": "GBP", "yen": "JPY", "yuan": "CNY", "rmb": "CNY",
        "rupee": "INR", "rupees": "INR", "won": "KRW", "franc": "CHF", "francs": "CHF", "swiss francs": "CHF", "real": "BRL", "reais": "BRL",
        "peso": "MXN", "pesos": "MXN", "rand": "ZAR", "lira": "TRY", "shekel": "ILS", "shekels": "ILS", "zloty": "PLN", "baht": "THB",
        "us dollars": "USD", "us dollar": "USD", "canadian dollars": "CAD", "canadian dollar": "CAD", "australian dollars": "AUD", "australian dollar": "AUD",
    ]
    private static let dollars: Set<String> = ["USD", "CAD", "AUD", "NZD", "HKD", "SGD"]

    /// - Parameter local: this Mac's currency, for "$" and for "20 eur" with nowhere to go.
    public init?(_ text: String, local: String = Locale.current.currency?.identifier ?? "USD") {
        let text = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard text.count <= 60, text.contains(where: { $0.isASCII && $0.isNumber }),
              let match = text.wholeMatch(of: /([$€£¥₹₩])?\s*(\d[\d,]*(?:\.\d+)?|\.\d+)\s*([^\d].*)?/),
              let amount = Double(match.2.replacingOccurrences(of: ",", with: "")), amount.isFinite else { return nil }
        let dollar = Self.dollars.contains(local) ? local : "USD"
        func code(_ word: String) -> String? {
            let word = word.trimmingCharacters(in: .whitespaces)
            switch word {
            case "$", "dollar", "dollars", "bucks": return dollar
            case "€": return "EUR"
            case "£": return "GBP"
            case "¥": return "JPY"
            case "₹": return "INR"
            case "₩": return "KRW"
            default: return Self.names[word] ?? (Self.supported.contains(word.uppercased()) ? word.uppercased() : nil)
            }
        }
        let symbol = match.1.map(String.init)
        // The space in front lets "$20 in eur", where nothing comes before "in", split like the rest.
        let rest = " " + (match.3.map(String.init) ?? "")
        var left = rest, target: String?
        for word in [" in ", " to ", " as ", " into "] {
            guard let range = rest.range(of: word, options: .backwards) else { continue }
            guard let named = code(String(rest[range.upperBound...])) else { return nil }
            left = String(rest[..<range.lowerBound])
            target = named
            break
        }
        left = left.trimmingCharacters(in: .whitespaces)
        guard let from = left.isEmpty ? symbol.flatMap(code) : code(left) else { return nil }
        if target == nil {
            // "5 pounds" is more likely a weight, and "20 try" isn't money.
            guard symbol != nil && left.isEmpty || left.uppercased() == from && from != "TRY" || Self.crypto[from] != nil,
                  Self.supported.contains(local) else { return nil }
            target = local
        }
        guard let to = target, from != to else { return nil }
        self.amount = amount
        self.from = from
        self.to = to
    }
}

/// One day's rates, each the amount of that currency that one `base` buys.
public struct CurrencyRates: Codable, Equatable, Sendable {
    public let base: String
    /// "2026-12-21", the day the bank published them.
    public let date: String
    public let rates: [String: Double]

    public init(base: String, date: String, rates: [String: Double]) {
        self.base = base
        self.date = date
        self.rates = rates
    }

    /// These rates with coins added, each given as its price in dollars. Only a table based on the dollar can take them.
    public func adding(dollarPrices: [String: Double]) -> CurrencyRates {
        guard base == "USD" else { return self }
        var all = rates
        for (code, price) in dollarPrices where price > 0 && price.isFinite { all[code] = 1 / price }
        return CurrencyRates(base: base, date: date, rates: all)
    }

    private func rate(_ code: String) -> Double? { code == base ? 1 : rates[code].flatMap { $0 > 0 ? $0 : nil } }

    public func answer(for request: CurrencyRequest, locale: Locale = .current) -> Calculator.Answer? {
        guard let from = rate(request.from), let to = rate(request.to) else { return nil }
        let value = request.amount / from * to
        guard value.isFinite else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = request.to
        // One yen in dollars is $0.0062, not $0.01.
        if value > 0, value < 0.1 { formatter.maximumFractionDigits = 4 }
        // A coin is worth a lot, so a useful amount of one is a long way past the decimal point.
        if CurrencyRequest.crypto[request.to] != nil {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = value >= 1 ? 4 : 8
        }
        guard let display = formatter.string(from: NSNumber(value: value)) else { return nil }
        let digits = formatter.maximumFractionDigits
        return .init(display: display, copyable: String(format: "%.\(digits)f", value))
    }
}
