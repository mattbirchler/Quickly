import Foundation

/// Math and unit conversion typed into the launcher: `42*1.08`,
/// `(1200/12)+15%`, `5 km in mi`, `72 f in c`.
///
/// The parser is written by hand, so nothing typed into the launcher is ever
/// evaluated by anything more powerful than this file. Input that isn't math
/// gives nil; it never throws or traps.
public enum Calculator {
    public struct Answer: Sendable, Equatable {
        /// What the row shows: "45.36", or "3.106856 mi".
        public let display: String
        /// What Return copies: the bare number, without grouping.
        public let copyable: String
    }

    public static func answer(for input: String) -> Answer? {
        let text = input.trimmingCharacters(in: .whitespaces)
        // Cheap rejection first: almost everything typed is an app name.
        guard text.count <= 200, text.unicodeScalars.contains(where: { digits.contains($0) || $0 == "π" })
                || text.lowercased().contains("pi") else { return nil }
        if let conversion = convert(text) { return conversion }
        var parser = Parser(text)
        guard let value = parser.parseAll(), parser.sawOperation, value.isFinite else { return nil }
        return Answer(display: format(value, grouping: true), copyable: format(value, grouping: false))
    }

    private static let digits = CharacterSet(charactersIn: "0123456789")

    // MARK: Units

    private static func convert(_ text: String) -> Answer? {
        let lower = text.lowercased()
        // Split at the last " in ", " to " or " as ": "5 in in cm" is inches.
        var split: (Range<String.Index>)?
        for word in [" in ", " to ", " as ", " -> "] {
            if let range = lower.range(of: word, options: .backwards), split == nil || range.lowerBound > split!.lowerBound {
                split = range
            }
        }
        guard let split else { return nil }
        let targetName = lower[split.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let target = Units.named(targetName) else { return nil }
        let left = String(lower[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)

        // The left side is a number (or math) followed by a unit: try the
        // longest unit name the text ends with first.
        var index = left.startIndex
        while index < left.endIndex {
            let unitName = left[index...].trimmingCharacters(in: .whitespaces)
            let amountText = String(left[..<index])
            if let source = Units.named(unitName), source.kind == target.kind, !amountText.isEmpty {
                var parser = Parser(amountText)
                if let amount = parser.parseAll(), amount.isFinite {
                    let value = target.fromBase(source.toBase(amount))
                    guard value.isFinite else { return nil }
                    // Six significant digits is plenty for a conversion,
                    // and "22.2222 °C" reads better than ten.
                    return Answer(display: format(value, grouping: true, significant: 6) + " " + target.symbol,
                                  copyable: format(value, grouping: false, significant: 6))
                }
            }
            index = left.index(after: index)
        }
        return nil
    }

    // MARK: Formatting

    static func format(_ value: Double, grouping: Bool, significant: Int = 10) -> String {
        if value == 0 { return "0" }
        let magnitude = abs(value)
        if magnitude >= 1e15 || magnitude < 1e-7 {
            return String(format: "%.6g", value)
        }
        // Rounding to ten significant digits hides binary noise like
        // 0.30000000000000004.
        let digitsBefore = max(0, Int(floor(log10(magnitude))) + 1)
        let fractionDigits = min(8, max(0, significant - digitsBefore))
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = grouping
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = fractionDigits
        let text = formatter.string(from: NSNumber(value: value)) ?? String(value)
        return text == "-0" ? "0" : text
    }
}

// MARK: - Parser

/// A recursive descent parser for arithmetic.
private struct Parser {
    private enum Token: Equatable {
        case number(Double)
        case word(String)
        case symbol(Character)
    }

    /// A value, and whether it was written as a percentage.
    private struct Operand {
        var value: Double
        var isPercent = false
    }

    private var tokens: [Token] = []
    private var position = 0
    private var valid = true
    /// A bare number isn't worth an answer row; an operation is.
    private(set) var sawOperation = false

    init(_ text: String) {
        tokenize(text)
    }

    mutating func parseAll() -> Double? {
        guard valid, !tokens.isEmpty, let result = expression(), position == tokens.count else { return nil }
        return result.isPercent ? result.value / 100 : result.value
    }

    private mutating func tokenize(_ text: String) {
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c == " " || c == "\u{a0}" {
                i += 1
            } else if c.isASCII, c.isNumber || (c == "." && i + 1 < characters.count && characters[i + 1].isNumber) {
                var literal = ""
                while i < characters.count {
                    let d = characters[i]
                    if d.isASCII, d.isNumber || d == "." {
                        literal.append(d)
                    } else if d == ",", i + 3 < characters.count, !literal.contains("."),
                              characters[(i + 1)...(i + 3)].allSatisfy({ $0.isASCII && $0.isNumber }),
                              i + 4 >= characters.count || !(characters[i + 4].isASCII && characters[i + 4].isNumber) {
                        // A comma followed by exactly three digits groups thousands.
                    } else {
                        break
                    }
                    i += 1
                }
                guard let number = Double(literal) else {
                    valid = false
                    return
                }
                tokens.append(.number(number))
            } else if c.isLetter {
                var word = ""
                while i < characters.count, characters[i].isLetter {
                    word.append(characters[i])
                    i += 1
                }
                tokens.append(.word(word.lowercased()))
            } else if "+-*/^%()×÷−".contains(c) {
                tokens.append(.symbol(c == "×" ? "*" : c == "÷" ? "/" : c == "−" ? "-" : c))
                i += 1
            } else {
                valid = false
                return
            }
        }
    }

    private var current: Token? { position < tokens.count ? tokens[position] : nil }

    private mutating func take(_ symbol: Character) -> Bool {
        guard current == .symbol(symbol) else { return false }
        position += 1
        return true
    }

    private mutating func take(word: String) -> Bool {
        guard current == .word(word) else { return false }
        position += 1
        return true
    }

    /// Sums and differences. "100 + 15%" adds fifteen percent of 100.
    private mutating func expression() -> Operand? {
        guard var left = term() else { return nil }
        while true {
            let sign: Double
            if take("+") { sign = 1 } else if take("-") { sign = -1 } else { break }
            guard let right = term() else { return nil }
            sawOperation = true
            let base = left.isPercent ? left.value / 100 : left.value
            let amount = right.isPercent ? base * right.value / 100 : right.value
            left = Operand(value: base + sign * amount)
        }
        return left
    }

    private mutating func term() -> Operand? {
        guard var left = unary() else { return nil }
        while true {
            let op: Character
            if take("*") || take(word: "x") || take(word: "of") || take(word: "times") {
                op = "*"
            } else if take("/") {
                op = "/"
            } else if take(word: "mod") {
                op = "m"
            } else {
                break
            }
            guard let right = unary() else { return nil }
            sawOperation = true
            let a = left.isPercent ? left.value / 100 : left.value
            let b = right.isPercent ? right.value / 100 : right.value
            switch op {
            case "*": left = Operand(value: a * b)
            case "/":
                guard b != 0 else { return nil }
                left = Operand(value: a / b)
            default:
                guard b != 0 else { return nil }
                left = Operand(value: a.truncatingRemainder(dividingBy: b))
            }
        }
        return left
    }

    private mutating func unary() -> Operand? {
        if take("-") {
            guard let operand = unary() else { return nil }
            return Operand(value: -operand.value, isPercent: operand.isPercent)
        }
        if take("+") { return unary() }
        return power()
    }

    private mutating func power() -> Operand? {
        guard var base = postfix() else { return nil }
        if take("^") {
            // Right associative: 2^3^2 is 2^9.
            guard let exponent = unary() else { return nil }
            sawOperation = true
            base = Operand(value: pow(base.value, exponent.isPercent ? exponent.value / 100 : exponent.value))
        }
        return base
    }

    private mutating func postfix() -> Operand? {
        guard var operand = primary() else { return nil }
        if take("%") {
            guard !operand.isPercent else { return nil }
            sawOperation = true
            operand.isPercent = true
        }
        return operand
    }

    private static let functions: [String: @Sendable (Double) -> Double] = [
        "sqrt": { $0.squareRoot() }, "abs": { abs($0) }, "round": { $0.rounded() },
        "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) },
        "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) },
        "ln": { log($0) }, "log": { log10($0) },
    ]

    private mutating func primary() -> Operand? {
        guard let token = current else { return nil }
        position += 1
        switch token {
        case .number(let value):
            return Operand(value: value)
        case .symbol("("):
            guard let inner = expression(), take(")") else { return nil }
            return inner
        case .word("pi"), .word("π"):
            sawOperation = true
            return Operand(value: .pi)
        case .word(let name):
            guard let function = Self.functions[name], take("("), let argument = expression(), take(")") else { return nil }
            sawOperation = true
            return Operand(value: function(argument.isPercent ? argument.value / 100 : argument.value))
        default:
            return nil
        }
    }
}

// MARK: - Units

/// A unit as a factor (and for temperature, an offset) to its kind's base
/// unit. Foundation's `Measurement` rounds several of these (a pound is
/// 0.453592 kg there), so the exact definitions live here.
private struct UnitDefinition {
    enum Kind { case length, mass, temperature, volume, speed, area, time, data, energy, power, pressure, angle }

    let kind: Kind
    let symbol: String
    let factor: Double
    var offset = 0.0

    func toBase(_ value: Double) -> Double { value * factor + offset }
    func fromBase(_ value: Double) -> Double { (value - offset) / factor }
}

private enum Units {
    static func named(_ name: String) -> UnitDefinition? {
        table[name] ?? table[name.replacingOccurrences(of: " ", with: "")]
    }

    private static let table: [String: UnitDefinition] = {
        var table: [String: UnitDefinition] = [:]
        func add(_ kind: UnitDefinition.Kind, _ symbol: String, _ factor: Double, offset: Double = 0, _ names: String...) {
            let unit = UnitDefinition(kind: kind, symbol: symbol, factor: factor, offset: offset)
            table[symbol.lowercased()] = unit
            for name in names { table[name] = unit }
        }
        // Length, in meters
        add(.length, "mm", 0.001, "millimeter", "millimeters")
        add(.length, "cm", 0.01, "centimeter", "centimeters")
        add(.length, "m", 1, "meter", "meters", "metre", "metres")
        add(.length, "km", 1000, "kilometer", "kilometers", "kilometre", "kilometres")
        add(.length, "in", 0.0254, "inch", "inches", "\"")
        add(.length, "ft", 0.3048, "foot", "feet", "'")
        add(.length, "yd", 0.9144, "yard", "yards")
        add(.length, "mi", 1609.344, "mile", "miles")
        add(.length, "nmi", 1852, "nauticalmile", "nauticalmiles")
        // Mass, in kilograms
        add(.mass, "mg", 0.000001, "milligram", "milligrams")
        add(.mass, "g", 0.001, "gram", "grams")
        add(.mass, "kg", 1, "kilo", "kilos", "kilogram", "kilograms")
        add(.mass, "oz", 0.028349523125, "ounce", "ounces")
        add(.mass, "lb", 0.45359237, "lbs", "pound", "pounds")
        add(.mass, "st", 6.35029318, "stone", "stones")
        add(.mass, "t", 1000, "tonne", "tonnes", "metricton", "metrictons")
        add(.mass, "tons", 907.18474, "ton")
        // Temperature, in kelvin
        add(.temperature, "°C", 1, offset: 273.15, "c", "celsius", "centigrade")
        add(.temperature, "°F", 5.0 / 9.0, offset: 459.67 * 5.0 / 9.0, "f", "fahrenheit")
        add(.temperature, "K", 1, "kelvin")
        // Volume, in liters (US customary)
        add(.volume, "mL", 0.001, "milliliter", "milliliters", "millilitre", "millilitres")
        add(.volume, "L", 1, "liter", "liters", "litre", "litres")
        add(.volume, "tsp", 0.00492892159375, "teaspoon", "teaspoons")
        add(.volume, "tbsp", 0.01478676478125, "tablespoon", "tablespoons")
        add(.volume, "fl oz", 0.0295735295625, "floz", "fluidounce", "fluidounces")
        add(.volume, "cups", 0.2365882365, "cup")
        add(.volume, "pt", 0.473176473, "pint", "pints")
        add(.volume, "qt", 0.946352946, "quart", "quarts")
        add(.volume, "gal", 3.785411784, "gallon", "gallons")
        // Speed, in meters per second
        add(.speed, "mph", 0.44704)
        add(.speed, "km/h", 1 / 3.6, "kph", "kmh")
        add(.speed, "m/s", 1, "mps")
        add(.speed, "kn", 1852.0 / 3600.0, "kt", "knot", "knots")
        // Area, in square meters
        add(.area, "ft²", 0.09290304, "sqft", "ft2", "squarefeet", "squarefoot")
        add(.area, "m²", 1, "sqm", "m2", "squaremeters", "squaremeter")
        add(.area, "km²", 1_000_000, "sqkm", "km2")
        add(.area, "mi²", 2_589_988.110336, "sqmi", "mi2", "squaremiles")
        add(.area, "acres", 4046.8564224, "acre")
        add(.area, "ha", 10_000, "hectare", "hectares")
        // Time, in seconds
        add(.time, "ms", 0.001, "millisecond", "milliseconds")
        add(.time, "s", 1, "sec", "secs", "second", "seconds")
        add(.time, "min", 60, "mins", "minute", "minutes")
        add(.time, "hr", 3600, "h", "hrs", "hour", "hours")
        add(.time, "days", 86_400, "d", "day")
        add(.time, "weeks", 604_800, "wk", "week")
        add(.time, "years", 31_557_600, "yr", "year")
        // Data, in bytes
        add(.data, "bits", 0.125, "bit")
        add(.data, "bytes", 1, "byte")
        add(.data, "KB", 1e3, "kilobyte", "kilobytes")
        add(.data, "MB", 1e6, "megabyte", "megabytes")
        add(.data, "GB", 1e9, "gigabyte", "gigabytes")
        add(.data, "TB", 1e12, "terabyte", "terabytes")
        add(.data, "KiB", 1024)
        add(.data, "MiB", 1_048_576)
        add(.data, "GiB", 1_073_741_824)
        add(.data, "Mbit", 125_000, "megabit", "megabits")
        add(.data, "Gbit", 125_000_000, "gigabit", "gigabits")
        // Energy, in joules
        add(.energy, "J", 1, "joule", "joules")
        add(.energy, "kJ", 1000)
        add(.energy, "cal", 4.184, "calorie", "calories")
        add(.energy, "kcal", 4184)
        add(.energy, "Wh", 3600)
        add(.energy, "kWh", 3_600_000)
        // Power, in watts
        add(.power, "W", 1, "watt", "watts")
        add(.power, "kW", 1000, "kilowatt", "kilowatts")
        add(.power, "hp", 745.69987158227, "horsepower")
        // Pressure, in pascals
        add(.pressure, "Pa", 1)
        add(.pressure, "kPa", 1000)
        add(.pressure, "psi", 6894.757293168)
        add(.pressure, "bar", 100_000, "bars")
        add(.pressure, "atm", 101_325)
        add(.pressure, "mmHg", 133.322387415)
        // Angle, in degrees
        add(.angle, "°", 1, "deg", "degree", "degrees")
        add(.angle, "rad", 180 / Double.pi, "radian", "radians")
        return table
    }()
}
