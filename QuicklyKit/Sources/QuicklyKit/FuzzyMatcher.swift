import Foundation

/// Text prepared once for matching: folded to lowercase without accents, with
/// a bonus per character for where it sits in a word.
public struct SearchKey: Sendable {
    /// UTF-16 units, lowercased and with accents removed.
    public let units: [UInt16]
    /// How good a place each unit is to start a match (word starts score high).
    let bonus: [UInt8]

    public init(_ text: String) {
        let plain = text.folding(options: .diacriticInsensitive, locale: nil)
        let original = Array(plain.utf16)
        var lower = Array(plain.lowercased().utf16)
        // Lowercasing can change the length (rare). Then give up on camelCase
        // bonuses and work from the lowercased text alone.
        let source = lower.count == original.count ? original : lower
        if lower.count != original.count { lower = source }
        var bonus = [UInt8](repeating: 0, count: source.count)
        var previous = CharClass.white
        for (i, unit) in source.enumerated() {
            let current = CharClass(unit)
            bonus[i] = Self.bonus(previous: previous, current: current)
            previous = current
        }
        self.units = lower
        self.bonus = bonus
    }

    private static func bonus(previous: CharClass, current: CharClass) -> UInt8 {
        guard current == .lower || current == .upper || current == .digit else { return 0 }
        switch previous {
        case .white: return Score.boundaryWhite
        case .delimiter: return Score.boundaryDelimiter
        case .other: return Score.boundary
        case .lower where current == .upper: return Score.camel
        case .lower where current == .digit, .upper where current == .digit: return Score.camel
        default: return 0
        }
    }
}

private enum CharClass {
    case white, delimiter, other, lower, upper, digit

    init(_ unit: UInt16) {
        switch unit {
        case 0x61...0x7A: self = .lower
        case 0x41...0x5A: self = .upper
        case 0x30...0x39: self = .digit
        case 0x20, 0x09, 0xA0: self = .white
        case 0x2F, 0x2D, 0x5F, 0x2E, 0x2C, 0x3A, 0x3B, 0x2B, 0x26: self = .delimiter
        case 0...0x7F: self = .other
        // Anything outside ASCII counts as a letter without case.
        default: self = .lower
        }
    }
}

/// fzf's scoring constants.
private enum Score {
    static let match: Int32 = 16
    static let gapStart: Int32 = -3
    static let gapExtension: Int32 = -1
    static let boundary: UInt8 = 8
    static let boundaryWhite: UInt8 = 10
    static let boundaryDelimiter: UInt8 = 9
    static let camel: UInt8 = 7
    static let consecutive: UInt8 = 4
    static let firstCharMultiplier: Int32 = 2
    static let invalid: Int32 = -1_000_000
}

/// Scores how well a query matches a key, the way fzf does: every query
/// character must appear in order, and matches at word starts and in runs
/// score higher. Finds the best alignment, not the first one.
///
/// Keeps its working memory between calls, so scoring allocates nothing.
/// Use one matcher per thread.
public final class FuzzyMatcher {
    private var scoreRow: [Int32] = []
    private var runRow: [Int32] = []
    private var previousScoreRow: [Int32] = []
    private var previousRunRow: [Int32] = []
    private var scoreGrid: [Int32] = []
    private var runGrid: [Int32] = []

    public init() {}

    /// The score for a query against a key, or nil when it doesn't match.
    public func score(_ query: [UInt16], in key: SearchKey) -> Int? {
        let m = query.count, n = key.units.count
        guard m > 0, m <= n, Self.isSubsequence(query, of: key.units) else { return nil }
        if scoreRow.count < n {
            scoreRow = [Int32](repeating: 0, count: n)
            runRow = scoreRow
            previousScoreRow = scoreRow
            previousRunRow = scoreRow
        }
        var best = Score.invalid
        key.units.withUnsafeBufferPointer { text in
            key.bonus.withUnsafeBufferPointer { bonus in
                query.withUnsafeBufferPointer { q in
                    for i in 0..<m {
                        swap(&scoreRow, &previousScoreRow)
                        swap(&runRow, &previousRunRow)
                        scoreRow.withUnsafeMutableBufferPointer { h in
                            runRow.withUnsafeMutableBufferPointer { c in
                                previousScoreRow.withUnsafeBufferPointer { ph in
                                    previousRunRow.withUnsafeBufferPointer { pc in
                                        let rowBest = Self.fillRow(i: i, n: n, q: q, text: text, bonus: bonus,
                                                                   h: h, c: c, ph: ph, pc: pc)
                                        if i == m - 1 { best = rowBest }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return best > Score.invalid / 2 ? Int(best) : nil
    }

    /// Which characters of the key the best match uses, as UTF-16 offsets.
    /// Slower than `score`, so call it only for rows that are shown.
    public func positions(_ query: [UInt16], in key: SearchKey) -> [Int]? {
        let m = query.count, n = key.units.count
        guard m > 0, m <= n, Self.isSubsequence(query, of: key.units) else { return nil }
        if scoreGrid.count < m * n {
            scoreGrid = [Int32](repeating: 0, count: m * n)
            runGrid = scoreGrid
        }
        var result: [Int]?
        key.units.withUnsafeBufferPointer { text in
            key.bonus.withUnsafeBufferPointer { bonus in
                query.withUnsafeBufferPointer { q in
                    scoreGrid.withUnsafeMutableBufferPointer { h in
                        runGrid.withUnsafeMutableBufferPointer { c in
                            var rowBest = Score.invalid
                            for i in 0..<m {
                                let row = UnsafeMutableBufferPointer(rebasing: h[(i * n)..<((i + 1) * n)])
                                let runs = UnsafeMutableBufferPointer(rebasing: c[(i * n)..<((i + 1) * n)])
                                let above = i > 0 ? UnsafeBufferPointer(rebasing: h[((i - 1) * n)..<(i * n)]) : UnsafeBufferPointer(row)
                                let aboveRuns = i > 0 ? UnsafeBufferPointer(rebasing: c[((i - 1) * n)..<(i * n)]) : UnsafeBufferPointer(runs)
                                rowBest = Self.fillRow(i: i, n: n, q: q, text: text, bonus: bonus,
                                                       h: row, c: runs, ph: above, pc: aboveRuns)
                            }
                            guard rowBest > Score.invalid / 2 else { return }
                            // Walk back from the best cell in the last row. A
                            // cell with a run count is one where a character
                            // matched; anything else is a gap.
                            var j = n - 1
                            let last = (m - 1) * n
                            while j >= 0, !(c[last + j] > 0 && h[last + j] == rowBest) { j -= 1 }
                            var found = [Int](repeating: 0, count: m)
                            var i = m - 1
                            while i >= 0, j >= 0 {
                                if c[i * n + j] > 0 {
                                    found[i] = j
                                    i -= 1
                                }
                                j -= 1
                            }
                            if i < 0 { result = found }
                        }
                    }
                }
            }
        }
        return result
    }

    /// Fills one row of the scoring table and returns the best score in it
    /// that ends on a matched character.
    @inline(__always)
    private static func fillRow(i: Int, n: Int, q: UnsafeBufferPointer<UInt16>, text: UnsafeBufferPointer<UInt16>,
                                bonus: UnsafeBufferPointer<UInt8>,
                                h: UnsafeMutableBufferPointer<Int32>, c: UnsafeMutableBufferPointer<Int32>,
                                ph: UnsafeBufferPointer<Int32>, pc: UnsafeBufferPointer<Int32>) -> Int32 {
        let wanted = q[i]
        var rowBest = Score.invalid
        var left = Score.invalid
        var leftRun: Int32 = 0
        for j in 0..<n {
            // Reaching this cell by skipping this character of the key.
            var gap = Score.invalid
            if left > Score.invalid / 2 {
                gap = left + (leftRun > 0 ? Score.gapStart : Score.gapExtension)
            }
            var matched = Score.invalid
            var run: Int32 = 0
            if text[j] == wanted, j >= i {
                let diagonal: Int32 = i == 0 ? 0 : (j > 0 ? ph[j - 1] : Score.invalid)
                if diagonal > Score.invalid / 2 {
                    run = (i > 0 && j > 0 ? pc[j - 1] : 0) + 1
                    var b = bonus[j]
                    if run > 1 {
                        let first = bonus[j - Int(run) + 1]
                        if b >= Score.boundary, b > first {
                            // A word start in the middle of a run begins a new run.
                            run = 1
                        } else {
                            b = max(b, max(Score.consecutive, first))
                        }
                    }
                    matched = diagonal + Score.match + Int32(b) * (i == 0 ? Score.firstCharMultiplier : 1)
                }
            }
            if matched >= gap, matched > Score.invalid / 2 {
                h[j] = matched
                c[j] = run
                if matched > rowBest { rowBest = matched }
            } else {
                h[j] = gap
                c[j] = 0
            }
            left = h[j]
            leftRun = c[j]
        }
        return rowBest
    }

    private static func isSubsequence(_ query: [UInt16], of text: [UInt16]) -> Bool {
        var i = 0
        let m = query.count
        for unit in text where unit == query[i] {
            i += 1
            if i == m { return true }
        }
        return false
    }

    /// A query folded the same way keys are.
    public static func fold(_ query: String) -> [UInt16] {
        Array(query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().utf16)
    }
}
