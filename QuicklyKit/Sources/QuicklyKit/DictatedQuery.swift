import Foundation

public enum DictatedQuery {
    /// Leading words shared with the previous pass are less likely to
    /// change. Ignore punctuation and case as the sentence takes shape.
    public static func stablePrefix(previous: String, current: String) -> String {
        func normalize(_ word: Substring) -> String {
            word.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let pairs = zip(previous.split(whereSeparator: \.isWhitespace), current.split(whereSeparator: \.isWhitespace))
        return pairs.prefix { normalize($0) == normalize($1) }.map { $1 }.joined(separator: " ")
    }

    /// How far to slide a line left so the words being spoken stay in view.
    /// `spoken` is where they end, which isn't the end of the line when
    /// dictating into the middle of a query.
    public static func scroll(spoken: Double, visible: Double, margin: Double = 12) -> Double {
        max(0, spoken + margin - visible)
    }

    /// AppKit selections use UTF-16. Return just the replacement so the field
    /// editor can perform an ordinary, undoable edit without moving focus.
    public static func insertion(_ speech: String, in query: String, replacing selection: NSRange) -> String? {
        guard let range = Range(selection, in: query) else { return nil }
        var words = speech.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Sentence punctuation from the recognizer would hide exact app hits.
        if words.hasSuffix("."), !words.hasSuffix("..") { words.removeLast() }
        guard !words.isEmpty else { return nil }
        if let left = query[..<range.lowerBound].last, left.isLetter || left.isNumber,
           let first = words.first, first.isLetter || first.isNumber { words = " " + words }
        if let right = query[range.upperBound...].first, right.isLetter || right.isNumber { words += " " }
        return words
    }
}
