import Testing
@testable import QuicklyKit

@Suite struct CalculatorTests {
    private func value(_ input: String) -> String? { Calculator.answer(for: input)?.copyable }
    private func shown(_ input: String) -> String? { Calculator.answer(for: input)?.display }

    @Test func arithmetic() {
        #expect(value("42*1.08") == "45.36")
        #expect(value("1 + 2 * 3") == "7")
        #expect(value("(1 + 2) * 3") == "9")
        #expect(value("10 / 4") == "2.5")
        #expect(value("2^10") == "1024")
        #expect(value("2^3^2") == "512")
        #expect(value("-3 + 5") == "2")
        #expect(value("3 x 4") == "12")
        #expect(value("7 × 6 ÷ 2") == "21")
        #expect(value("10 mod 3") == "1")
    }

    @Test func percentages() {
        #expect(value("(1200/12)+15%") == "115")
        #expect(value("200 - 10%") == "180")
        #expect(value("20% of 150") == "30")
        #expect(value("50 * 10%") == "5")
        #expect(value("15%") == "0.15")
    }

    @Test func functionsAndConstants() {
        #expect(value("sqrt(144)") == "12")
        #expect(value("2 * pi") == "6.28318531")
        #expect(value("round(2.6) + floor(2.6)") == "5")
    }

    @Test func hidesFloatingPointNoise() {
        #expect(value("0.1 + 0.2") == "0.3")
        #expect(value("1/3") == "0.33333333")
    }

    @Test func groupsThousandsForDisplayOnly() {
        #expect(shown("1,200 * 1000") == "1,200,000")
        #expect(value("1,200 * 1000") == "1200000")
        #expect(value("1,2 + 1") == nil)
    }

    @Test func unitConversion() {
        #expect(shown("5 km in mi") == "3.10685596 mi")
        #expect(shown("72 f in c") == "22.22222222 °C")
        #expect(shown("100 c to f") == "212 °F")
        #expect(shown("5km in m") == "5,000 m")
        #expect(shown("5 in in cm") == "12.7 cm")
        #expect(shown("1 gb in mb") == "1,000 MB")
        #expect(shown("90 min in hours") == "1.5 hr")
        #expect(shown("2 weeks in days") == "14 days")
        #expect(shown("(2+3) lb in kg") == "2.26796185 kg")
        #expect(shown("60 mph in km/h") == "96.56064 km/h")
    }

    @Test func refusesToMixKindsOfUnit() {
        #expect(value("5 km in kg") == nil)
        #expect(value("5 km in parsecs") == nil)
    }

    @Test func plainTextIsNotMath() {
        for input in ["safari", "1password", "7zip", "x", "42", "3.5", "pizza", "turn off my computer in 10 minutes",
                      "", "(", "1 +", "* 2", "2 ** 3", "1.2.3 + 1", "sqrt", "5 / 0", "abc + 1"] {
            #expect(Calculator.answer(for: input) == nil, "\(input)")
        }
    }

    @Test func survivesHostileInput() {
        _ = Calculator.answer(for: String(repeating: "(", count: 150) + "1")
        _ = Calculator.answer(for: String(repeating: "9", count: 190) + "^9")
        _ = Calculator.answer(for: "1e999 * 1")
        _ = Calculator.answer(for: "10; rm -rf ~")
        #expect(Calculator.answer(for: "9999999999^9999") == nil)
    }
}
