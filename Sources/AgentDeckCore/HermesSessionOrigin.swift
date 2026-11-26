import Foundation
import SQLite3

enum HermesSessionOrigin {
    static func isGUI(source: String, originalSource: String?) -> Bool {
        // Both CLI and desktop sessions become "local" after a turn starts.
        // Prefer the frozen creation source; retain older gateways' unclassified
        // local sessions when no provenance is available.
        let origin = source == "local" ? (originalSource ?? source) : source
        return ["desktop", "gui", "web", "local"].contains(origin)
    }

    /// Read only provenance for IDs already returned by the authenticated gateway.
    /// Never load policy JSON into memory: it can contain unrelated configuration.
    static func savedSources(profile: String, sessionIDs: [String]) -> [String: String] {
        guard profile.hasPrefix("/"), !sessionIDs.isEmpty else { return [:] }
        let path = URL(fileURLWithPath: profile).appendingPathComponent("state.db").path
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            if let connection { sqlite3_close(connection) }; return [:]
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 100)
        // Prepare separately: older databases may have receipts but no
        // created_source column (or session rows but no receipt table).
        let queries = [
            "SELECT CASE WHEN json_valid(value) THEN json_extract(value, '$.policy.source') END FROM state_meta WHERE key = 'gateway.local_policy.v1:' || ?1",
            "SELECT created_source FROM sessions WHERE id = ?1"
        ]
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var result = [String: String]()
        for sql in queries {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(statement) }
            for id in sessionIDs where result[id] == nil {
                sqlite3_reset(statement); sqlite3_clear_bindings(statement)
                guard sqlite3_bind_text(statement, 1, id, -1, transient) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_ROW,
                      sqlite3_column_type(statement, 0) == SQLITE_TEXT,
                      let text = sqlite3_column_text(statement, 0) else { continue }
                let source = String(cString: text)
                if !["", "local", "unknown"].contains(source) { result[id] = source }
            }
        }
        return result
    }
}
