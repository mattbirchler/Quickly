import AppKit
import QuartzCore

/// Timings for the two things that have to feel instant. Shown in a footer
/// in development builds, and appended to a log the benchmark reads.
final class Perf {
    static let shared = Perf()

    /// Milliseconds from the hotkey press to the frame the panel is in.
    private(set) var lastShow: Double?
    /// Milliseconds of work between a key press and its results being drawn.
    private(set) var lastSearch: Double?
    private(set) var showSamples: [Double] = []
    private(set) var searchSamples: [Double] = []
    private(set) var emojiSamples: [Double] = []
    var onChange: (() -> Void)?

    func recordShow(_ ms: Double) {
        lastShow = ms
        showSamples.append(ms)
        onChange?()
    }

    func recordSearch(_ ms: Double) {
        lastSearch = ms
        searchSamples.append(ms)
        onChange?()
    }

    func recordEmoji(_ ms: Double) {
        lastSearch = ms
        emojiSamples.append(ms)
        onChange?()
    }

    func reset() {
        showSamples = []
        searchSamples = []
        emojiSamples = []
    }

    var summary: String {
        var parts: [String] = []
        if let lastShow { parts.append(String(format: "shown in %.1f ms", lastShow)) }
        if let lastSearch { parts.append(String(format: "results in %.2f ms", lastSearch)) }
        return parts.joined(separator: "   ")
    }

    static func percentile(_ samples: [Double], _ p: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count) * p).rounded(.up)) - 1)]
    }
}
