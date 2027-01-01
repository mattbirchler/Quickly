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

    @Test func programmerNumbers() {
        #expect(value("0xff") == "255")
        #expect(value("0xFF + 1") == "256")
        #expect(value("0b1010") == "10")
        #expect(value("255 in hex") == "0xFF")
        #expect(value("10 to binary") == "0b1010")
        #expect(value("0x10 in decimal") == "16")
        #expect(value("8 in octal") == "0o10")
        #expect(value("1.5 in hex") == nil)
        #expect(value("1e6") == "1000000")
        #expect(value("2.5e-3 * 2") == "0.005")
        #expect(value("17 % 5") == "2")
        #expect(value("10!") == "3628800")
        #expect(value("3! + 1") == "7")
        #expect(value("0!") == "1")
        #expect(value("2.5!") == nil)
        #expect(value("171!") == nil)
    }

    @Test func everydayWording() {
        #expect(value("20% off 80") == "64")
        #expect(value("half of 90") == "45")
        #expect(value("a third of 90") == "30")
        #expect(value("double 21") == "42")
        #expect(value("$20 + 15%") == "23")
        #expect(value("half") == nil)
        #expect(value("$20") == nil)
    }

    @Test func amountsInMoreThanOneUnit() {
        #expect(shown("5 feet 10 inches in cm") == "177.8 cm")
        #expect(shown("5'10\" in cm") == "177.8 cm")
        #expect(shown("2 hours 30 minutes in minutes") == "150 min")
        #expect(shown("1 hour and 15 minutes in seconds") == "4,500 s")
        #expect(shown("5 feet 10 kg in cm") == nil)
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
        #expect(shown("5 km in mi") == "3.10686 mi")
        #expect(shown("72 f in c") == "22.2222 °C")
        #expect(shown("100 c to f") == "212 °F")
        #expect(shown("5km in m") == "5,000 m")
        #expect(shown("5 in in cm") == "12.7 cm")
        #expect(shown("1 gb in mb") == "1,000 MB")
        #expect(shown("90 min in hours") == "1.5 hr")
        #expect(shown("2 weeks in days") == "14 days")
        #expect(shown("(2+3) lb in kg") == "2.26796 kg")
        #expect(shown("60 mph in km/h") == "96.5606 km/h")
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
