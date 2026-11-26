import XCTest
import SQLite3
@testable import AgentDeckCore

final class HermesSessionOriginTests: XCTestCase {
    func testNormalizedTerminalSessionsAreNotGUI() {
        for source in ["cli", "tui", "cron", "tool", "oneshot", "acp"] {
            XCTAssertFalse(HermesSessionOrigin.isGUI(source: source, originalSource: nil), source)
            XCTAssertFalse(HermesSessionOrigin.isGUI(source: "local", originalSource: source), source)
        }
        for source in ["desktop", "gui", "web"] {
            XCTAssertTrue(HermesSessionOrigin.isGUI(source: source, originalSource: nil), source)
            XCTAssertTrue(HermesSessionOrigin.isGUI(source: "local", originalSource: source), source)
        }
        XCTAssertTrue(HermesSessionOrigin.isGUI(source: "local", originalSource: nil), "Keep compatibility with older gateways")
    }

    func testProvenanceUsesExactSessionAndHandlesOlderSchemasReadOnly() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ad-hermes-origin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let database = home.appendingPathComponent("state.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE state_meta(key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE sessions(id TEXT PRIMARY KEY, created_source TEXT);
        INSERT INTO state_meta VALUES ('gateway.local_policy.v1:terminal', '{"policy":{"source":"cli"}}');
        INSERT INTO state_meta VALUES ('gateway.local_policy.v1:desktop', '{"policy":{"source":"gui"}}');
        INSERT INTO state_meta VALUES ('gateway.local_policy.v1:broken', 'invalid json');
        INSERT INTO state_meta VALUES ('gateway.local_policy.v1:unknown', '{"policy":{"source":"local"}}');
        INSERT INTO sessions VALUES ('terminal', 'desktop'), ('broken', 'tui'), ('fallback', 'cli'), ('unknown', 'web');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let before = try Data(contentsOf: database)
        let ids = ["terminal", "desktop", "broken", "fallback", "unknown", "missing", "' OR 1=1 --"]
        let sources = HermesSessionOrigin.savedSources(profile: home.path, sessionIDs: ids)
        XCTAssertEqual(sources, ["terminal": "cli", "desktop": "gui", "broken": "tui", "fallback": "cli", "unknown": "web"])
        XCTAssertEqual(try Data(contentsOf: database), before)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE sessions", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(HermesSessionOrigin.savedSources(profile: home.path, sessionIDs: ids), ["terminal": "cli", "desktop": "gui"])
        XCTAssertTrue(HermesSessionOrigin.savedSources(profile: home.appendingPathComponent("missing").path, sessionIDs: ids).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("missing/state.db").path))
    }
}
