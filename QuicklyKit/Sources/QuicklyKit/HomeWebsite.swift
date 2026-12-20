import Foundation
import SQLite3

/// Local, read-only snapshots of a history database selected by the user.
/// Only one page per host. Never persist the results or fetch site metadata.
public struct HomeWebsite: Equatable, Sendable {
    public let url: URL
    public let host: String
    public let title: String

    public enum Problem: Error { case inaccessible, unsupported, busy }

    public static func recent(in file: URL) throws -> [Self] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { throw Problem.inaccessible }
        sqlite3_busy_timeout(db, 150)
        let queries = [
            "SELECT url, title FROM urls WHERE last_visit_time > 0 AND hidden = 0 ORDER BY last_visit_time DESC LIMIT 400",
            "SELECT url, title FROM moz_places WHERE last_visit_date > 0 AND hidden = 0 ORDER BY last_visit_date DESC LIMIT 400",
            "SELECT i.url, v.title FROM history_visits v JOIN history_items i ON i.id = v.history_item ORDER BY v.visit_time DESC LIMIT 400"
        ]
        for query in queries {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { continue }
            var result: [Self] = []
            var seen = Set<String>()
            while result.count < 100 {
                try Task.checkCancellation()
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else { throw Problem.busy }
                guard let value = sqlite3_column_text(statement, 0),
                      let url = URL(string: String(cString: value)), ["https", "http"].contains(url.scheme?.lowercased()),
                      url.user == nil, url.password == nil, let host = url.host?.lowercased(), !host.isEmpty,
                      seen.insert(host).inserted else { continue }
                let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                result.append(.init(url: url, host: host, title: title.isEmpty ? host : String(title.prefix(180))))
            }
            return result
        }
        throw Problem.unsupported
    }
}
