import XCTest
@testable import AgentDeckCore

final class TerminalWindowLayoutTests: XCTestCase {
    let split = "ab12,120x40,0,0{59x40,0,0,3,60x40,60,0[60x19,60,0,8,60x20,60,20,12]}"
    func testNestedSplitsAndPaneIDsSurviveZoom() throws {
        let layout = try XCTUnwrap(TerminalWindowLayout.parse(split, zoomed: true))
        XCTAssertEqual(layout.width, 120)
        XCTAssertEqual(layout.height, 40)
        XCTAssertEqual(layout.panes.map(\.id), ["%3", "%8", "%12"])
        XCTAssertEqual(layout.panes[2].x, 60)
        XCTAssertEqual(layout.panes[2].y, 20)
        XCTAssertEqual(layout.panes[2].height, 20)
        XCTAssertTrue(layout.zoomed)
        XCTAssertEqual(TerminalWindowLayout.parse("abcd,80x24,0,0,33")?.panes.first?.id, "%33")
        for invalid in ["", "80x24", "abcd,0x24,0,0,1", "abcd,80x24,0,0{90x24,0,0,1}", "abcd,80x24,0,0{39x24,0,0,1,40x24,40,0,1}"] {
            XCTAssertNil(TerminalWindowLayout.parse(invalid), invalid)
        }
    }
    func testTmuxRowCarriesExactLocationAndTargetLayout() throws {
        var fields = ["1", "my-session", "2", "%8", "100", "codex", "/project", "", "", "0", "", "thread", "editor", split, "1", "1"]
        let pane = try XCTUnwrap(Tmux.parse(fields.joined(separator: Tmux.separator), socket: "/tmp/test", processes: [], tracked: [:]))
        XCTAssertEqual(pane.session, "my-session")
        XCTAssertEqual(pane.window, "2")
        XCTAssertEqual(pane.terminalWindowName, "editor")
        XCTAssertEqual(pane.terminalPaneIndex, 1)
        XCTAssertEqual(pane.terminalLayout?.panes.count, 3)
        fields[3] = "%99"
        XCTAssertNil(Tmux.parse(fields.joined(separator: Tmux.separator), socket: "/tmp/test", processes: [], tracked: [:])?.terminalLayout)
    }
    func testJSONLayoutUsesPaneIDsAcrossVersions() throws {
        let json = #"{"V":2,"L":{"t":"h","w":80,"h":24,"x":0,"y":0,"c":[{"t":"p","w":39,"h":24,"x":0,"y":0,"i":0,"I":"%3"},{"t":"p","w":40,"h":24,"x":40,"y":0,"i":1,"I":"%8"}]}}"#
        let legacy = "abcd,80x24,0,0{39x24,0,0,3,40x24,40,0,8}"
        let layout = try XCTUnwrap(TerminalWindowLayout.parse(json, zoomed: true))
        XCTAssertEqual(layout, TerminalWindowLayout.parse(legacy, zoomed: true))
        XCTAssertNil(TerminalWindowLayout.parse(json.replacingOccurrences(of: "%8", with: "%3")))
    }
    func testLiveTmuxLayoutIncludesNonAgentPanesWithoutChangingSelection() throws {
        guard ProcessInfo.processInfo.environment["AGENTDECK_INTEGRATION"] == "1" else { throw XCTSkip("Requires isolated tmux") }
        let root = URL(fileURLWithPath: "/private/tmp/ad-layout-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = Tmux(), socket = root.appendingPathComponent("socket").path
        defer { _ = try? client.call(["kill-server"], socket: socket); try? FileManager.default.removeItem(at: root) }
        let boot = try Command.run(client.executable, ["-f", "/dev/null", "-S", socket, "new-session", "-d", "-x", "120", "-y", "40", "-s", "layout-test", "/bin/sleep 60"])
        XCTAssertEqual(boot.status, 0)
        _ = try client.call(["set-option", "-p", "-t", "%0", "@agentdeck_kind", "custom"], socket: socket)
        _ = try client.call(["split-window", "-h", "-d", "-t", "%0", "/bin/sleep 60"], socket: socket)
        _ = try client.call(["split-window", "-v", "-d", "-t", "%1", "/bin/sleep 60"], socket: socket)
        _ = try client.call(["rename-window", "-t", "layout-test:0", "three-panes"], socket: socket)
        _ = try client.call(["new-window", "-d", "-t", "layout-test:7", "/bin/sleep 60"], socket: socket)
        _ = try client.call(["new-session", "-d", "-s", "other-session", "/bin/sleep 60"], socket: socket)
        let initial = try XCTUnwrap(client.scan(onlySockets: [socket]).panes.first)
        let layout = try XCTUnwrap(initial.terminalLayout)
        XCTAssertEqual(layout.panes.count, 3)
        XCTAssertEqual(initial.terminalWindowName, "three-panes")
        XCTAssertEqual(initial.terminalWindowIndices, [0, 7], "Include non-agent windows without counting splits or other sessions")
        _ = try client.call(["resize-pane", "-Z", "-t", "%0"], socket: socket)
        let zoomed = try XCTUnwrap(client.scan(onlySockets: [socket]).panes.first?.terminalLayout)
        XCTAssertEqual(zoomed.panes, layout.panes)
        XCTAssertTrue(zoomed.zoomed)
        let selection = try client.call(["display-message", "-p", "-t", "%0", "#{pane_active}|#{window_zoomed_flag}"], socket: socket)
        XCTAssertEqual(selection.trimmingCharacters(in: .whitespacesAndNewlines), "1|1")
    }
    func testWindowDotsUseDistinctRealIndexesWithinEachSession() {
        func row(_ session: String, _ window: String) -> String {
            ["1", session, window, "%0", "100", "zsh", "/project", "", "", "0", "", ""].joined(separator: Tmux.separator)
        }
        let windows = Tmux.windowsBySession([row("work", "9"), row("work", "1"), row("work", "4"), row("work", "4"), row("other", "2"), row("work", "invalid"), "bad row"])
        XCTAssertEqual(windows["work"], [1, 4, 9])
        XCTAssertEqual(windows["other"], [2])
    }
}
