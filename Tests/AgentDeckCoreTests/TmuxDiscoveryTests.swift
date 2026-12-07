import XCTest
@testable import AgentDeckCore

final class TmuxDiscoveryTests: XCTestCase {
    func testDeadPaneWithHiddenRootPIDKeepsItsTrackedIdentity() throws {
        let row = ["1", "work", "0", "%1", "-1", "", "/tmp", "", "", "1", "0"].joined(separator: Tmux.separator)
        let socket = Tmux.canonicalSocket("/private/tmp/ad-dead-pane")
        let key = "\(socket)|1|%1|123"
        let pane = try XCTUnwrap(Tmux.parse(row, socket: socket, processes: [], tracked: [key: .codex]))
        XCTAssertEqual(pane.id, key)
        XCTAssertEqual(pane.pid, -1)
        XCTAssertTrue(pane.dead)
        XCTAssertNil(Tmux.parse(row, socket: socket, processes: [], tracked: [key: .codex, "\(socket)|1|%1|124": .claude]))
    }
    func testDiscoveryPreservesFieldsAndUnicodeWithoutTerminalLocale() throws {
        guard ProcessInfo.processInfo.environment["AGENTDECK_INTEGRATION"] == "1" else { throw XCTSkip("Requires isolated tmux") }
        let root = URL(fileURLWithPath: "/private/tmp/ad-locale-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = Tmux(), socket = root.appendingPathComponent("socket").path
        defer { _ = try? original.call(["kill-server"], socket: socket); try? FileManager.default.removeItem(at: root) }
        let output = "任务正在运行 🚀"
        let boot = try Command.run(original.executable, ["-u", "-f", "/dev/null", "-S", socket, "new-session", "-d", "-s", "finder-test", "-c", root.path,
            "printf '%s\\n' " + Command.quote(output) + "; exec /bin/sleep 60"])
        XCTAssertEqual(boot.status, 0, boot.stderr)
        _ = try original.call(["set-option", "-p", "-t", "%0", "@agentdeck_kind", "custom"], socket: socket)
        _ = try original.call(["set-option", "-p", "-t", "%0", "@agentdeck_title", "中文任务 🚀"], socket: socket)
        _ = try original.call(["select-pane", "-t", "%0", "-T", "终端标题"], socket: socket)
        for _ in 0..<50 {
            if try original.call(["capture-pane", "-p", "-t", "%0"], socket: socket).contains(output) { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        // Finder supplies no locale; an explicit C locale must work too. A wrapper
        // isolates the child environment without mutating the test process globals.
        for locale in ["", "LC_ALL=C"] {
            let wrapper = root.appendingPathComponent("tmux-without-terminal-locale")
            try """
            #!/bin/sh
            exec /usr/bin/env -i PATH=/usr/bin:/bin HOME=\(Command.quote(root.path)) \(locale) \(Command.quote(original.executable)) "$@"
            """.write(to: wrapper, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: wrapper.path)
            let client = Tmux(executable: wrapper.path)
            let scan = client.scan(onlySockets: [socket])
            XCTAssertTrue(scan.errors.isEmpty, scan.errors.joined(separator: "\n"))
            XCTAssertEqual(scan.panes.count, 1, "Locale '\(locale)' must not silently lose the pane")
            let pane = try XCTUnwrap(scan.panes.first)
            XCTAssertEqual(pane.title, "中文任务 🚀")
            XCTAssertEqual(pane.terminalTitle, "终端标题")
            XCTAssertTrue(pane.output.contains(output), pane.output)
            XCTAssertEqual(pane.directory, root.path)
            XCTAssertTrue(scan.successfulSockets.contains(Tmux.canonicalSocket(socket)))
        }
    }

    func testMalformedPaneDataReportsFailureInsteadOfClosingKnownAgents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ad-malformed-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("tmux")
        try "#!/bin/sh\nprintf '%s\\n' '1_session_0_%0_2_codex_/tmp___0__title'\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let socket = root.appendingPathComponent("socket").path
        let scan = Tmux(executable: executable.path).scan(onlySockets: [socket])
        XCTAssertTrue(scan.panes.isEmpty)
        XCTAssertFalse(scan.errors.isEmpty, "Malformed output must be visible in connection status")
        XCTAssertFalse(scan.successfulSockets.contains(Tmux.canonicalSocket(socket)), "An invalid scan is not evidence that sessions closed")
    }
    func testEmptySuccessfulCommandIsNotEvidenceThatAllSessionsClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ad-empty-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("tmux")
        try "#!/bin/sh\nexit 0\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let socket = root.appendingPathComponent("socket").path
        let scan = Tmux(executable: executable.path).scan(onlySockets: [socket])
        XCTAssertFalse(scan.errors.isEmpty)
        XCTAssertFalse(scan.successfulSockets.contains(Tmux.canonicalSocket(socket)))
    }
    func testMissingProcessSnapshotPreservesTrackedPane() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ad-process-race-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("tmux"), socket = root.appendingPathComponent("socket").path
        // A non-existent PID models a pane created after ps took its snapshot.
        let row = ["1", "test", "0", "%0", "2147483647", "zsh", "/tmp", "", "", "0", "", ""].joined(separator: Tmux.separator)
        try ("#!/bin/sh\nprintf '%s\\n' " + Command.quote(row) + "\n").write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        FileManager.default.createFile(atPath: socket, contents: Data())
        let key = "\(Tmux.canonicalSocket(socket))|1|%0|2147483647"
        let scan = Tmux(executable: executable.path).scan(tracked: [key: .codex], onlySockets: [socket], captureOutput: false)
        XCTAssertTrue(scan.panes.isEmpty)
        XCTAssertFalse(scan.successfulSockets.contains(Tmux.canonicalSocket(socket)), "Missing ps data must not hide the previously detected agent")
    }

    func testClosingOneSessionKeepsOthersAndDetectsNewSession() throws {
        guard ProcessInfo.processInfo.environment["AGENTDECK_INTEGRATION"] == "1" else { throw XCTSkip("Requires isolated tmux") }
        let root = URL(fileURLWithPath: "/private/tmp/ad-sessions-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = Tmux(), socket = root.appendingPathComponent("socket").path
        defer { _ = try? client.call(["kill-server"], socket: socket); try? FileManager.default.removeItem(at: root) }
        let boot = try Command.run(client.executable, ["-u", "-f", "/dev/null", "-S", socket, "new-session", "-d", "-s", "first", "/bin/sleep 60"])
        XCTAssertEqual(boot.status, 0, boot.stderr)
        _ = try client.call(["set-option", "-p", "-t", "first:", "@agentdeck_kind", "custom"], socket: socket)
        _ = try client.call(["new-session", "-d", "-s", "second", "/bin/sleep 60"], socket: socket)
        _ = try client.call(["set-option", "-p", "-t", "second:", "@agentdeck_kind", "custom"], socket: socket)
        let initial = client.scan(onlySockets: [socket], captureOutput: false)
        XCTAssertTrue(initial.errors.isEmpty)
        XCTAssertEqual(initial.panes.count, 2)
        let tracked = Dictionary(uniqueKeysWithValues: initial.panes.map { ($0.id, $0.kind) })
        var monitor = Monitor()
        _ = monitor.ingest(initial, events: [])
        _ = try client.call(["kill-session", "-t", "first"], socket: socket)
        let afterExit = client.scan(tracked: tracked, onlySockets: [socket], captureOutput: false)
        _ = monitor.ingest(afterExit, events: [])
        XCTAssertEqual(monitor.records.values.filter { $0.isVisible(at: Date()) }.map { $0.pane.session }, ["second"])
        _ = try client.call(["new-session", "-d", "-s", "third", "/bin/sleep 60"], socket: socket)
        _ = try client.call(["set-option", "-p", "-t", "third:", "@agentdeck_kind", "custom"], socket: socket)
        _ = monitor.ingest(client.scan(tracked: tracked, onlySockets: [socket], captureOutput: false), events: [])
        XCTAssertEqual(Set(monitor.records.values.filter { $0.isVisible(at: Date()) }.map { $0.pane.session }), ["second", "third"])
    }
}
