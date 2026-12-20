import Foundation
import Testing
import QuicklyKit

@MainActor @Suite struct LauncherHistoryTests {
    private func withHistory(_ body: (LauncherHistory, UserDefaults) -> Void) {
        let suite = "launcher-history-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(LauncherHistory(defaults: defaults), defaults)
    }

    @Test func browsingIsBoundedAndRestoresTheDraftAndSelection() {
        withHistory { history, defaults in
            let draft = LauncherHistory.Input("notes 📚", selection: NSRange(location: 6, length: 2))
            #expect(history.older(from: draft) == nil)
            #expect(history.newer() == nil)
            history.submit("first")
            history.submit("second 🐈")
            let latest = history.older(from: draft)
            #expect(latest?.text == "second 🐈")
            #expect(latest?.selection == NSRange(location: 9, length: 0))
            #expect(history.older(from: .init("second 🐈"))?.text == "first")
            #expect(history.older(from: .init("first"))?.text == "first")
            #expect(history.newer() == latest)
            #expect(history.newer() == draft)
            #expect(history.newer() == nil)
            #expect(LauncherHistory(defaults: defaults).entries == ["second 🐈", "first"])
        }
    }

    @Test func onlyDistinctNonemptySubmissionsAreRetained() {
        withHistory { history, _ in
            for i in 0...LauncherHistory.limit { history.submit("query \(i)") }
            history.submit("  query 1  ")
            history.submit("query 1")
            history.submit(" \n ")
            #expect(history.entries.count == LauncherHistory.limit)
            #expect(history.entries.first == "query 1")
            #expect(history.entries.last == "query 2")
            #expect(!history.entries.contains("query 0"))
        }
    }

    @Test func editingOrReopeningStartsFresh() {
        withHistory { history, _ in
            history.submit("original")
            _ = history.older(from: .init("draft"))
            history.reset()
            #expect(history.newer() == nil)
            #expect(history.older(from: .init(""))?.text == "original")
            history.submit("edited")
            #expect(history.position == 0)
            #expect(history.entries == ["edited", "original"])
        }
    }

    @Test func clearAndDisableForgetSavedText() {
        withHistory { history, defaults in
            history.submit("first")
            _ = history.older(from: .init("draft"))
            history.clear()
            #expect(history.newer() == nil)
            #expect(LauncherHistory(defaults: defaults).entries.isEmpty)
            history.submit("second")
            history.enabled = false
            history.submit("ignored")
            let reopened = LauncherHistory(defaults: defaults)
            #expect(!reopened.enabled)
            reopened.enabled = true
            #expect(reopened.entries.isEmpty)
            reopened.submit("third")
            #expect(reopened.entries == ["third"])
        }
    }
}
