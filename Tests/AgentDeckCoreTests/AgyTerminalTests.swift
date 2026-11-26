import XCTest
@testable import AgentDeckCore

final class AgyTerminalTests: XCTestCase {
    static let idle = """
    ────────────────────────────────
    > Auto mode: edits & safe commands auto-approved (shift+tab to cycle)
    ────────────────────────────────
    ? for shortcuts                       auto · Claude Sonnet 5.5 · medium


    """

    func testNativeExecutableAndHomebrewWrapperDetection() throws {
        for command in ["agy", "/opt/homebrew/bin/agy --continue", "/opt/homebrew/Caskroom/antigravity-cli/1.5.16/antigravity --model claude-sonnet --effort medium", "bash /opt/homebrew/bin/agy --resume abc", "antigravity --remote-control", "agy --project update", "agy --model=sonnet -i explain mcp", "agy --prompt-interactive update the tests"] {
            XCTAssertEqual(AgentKind.detect(command), .agy, command)
        }
        for command in ["vim /opt/homebrew/bin/agy", "rg antigravity README.md", "bash -c agy", "/Applications/Antigravity.app/Contents/MacOS/antigravity", "agy update", "antigravity acp", "antigravity remote-control start", "agy --model sonnet models", "agy --project update --help", "agy --log-file=/tmp/test mcp list", "agy -p hello", "agy --print=hello", "agy --prompt hello", "agy --input-format stream-json", "agy --version"] {
            XCTAssertNil(AgentKind.detect(command), command)
        }
        XCTAssertEqual(AgentKind.agy.executable, "agy")
        let args = ["--model", "sonnet", "--resume", "abc"]
        XCTAssertEqual(try Launch.arguments(kind: .agy, original: args, helper: "/helper", paneKey: "key"), args)
    }

    func testTmuxBasenameDoesNotTurnBackgroundServiceIntoAgent() throws {
        let row = ["1", "work", "0", "%1", "100", "antigravity", "/project", "", "", "0", "", ""].joined(separator: Tmux.separator)
        let live = ProcessEntry.parse("100 1 zsh\n101 100 /opt/bin/antigravity --continue")
        let pane = try XCTUnwrap(Tmux.parse(row, socket: "/tmp/fixture", processes: live, tracked: [:]))
        XCTAssertEqual(pane.kind, .agy)
        XCTAssertTrue(pane.agentRunning)
        XCTAssertEqual(ProcessEntry.interactiveAgent(root: 100, kind: .agy, entries: live)?.pid, 101)
        let background = ProcessEntry.parse("100 1 zsh\n101 100 /opt/bin/antigravity remote-control start")
        XCTAssertNil(Tmux.parse(row, socket: "/tmp/fixture", processes: background, tracked: [:]))
        let closed = try XCTUnwrap(Tmux.parse(row, socket: "/tmp/fixture", processes: background, tracked: [pane.id: .agy]))
        XCTAssertFalse(closed.agentRunning)
    }

    func testObservedIdleTrustAndExecutionSignals() {
        XCTAssertEqual(ScreenSignal.read(Self.idle, kind: .agy)?.status, .idle)
        XCTAssertEqual(ScreenSignal.read("Do you want to proceed?\n" + Self.idle, kind: .agy)?.status, .idle)
        XCTAssertNil(ScreenSignal.read("> A Markdown quote\nordinary output", kind: .agy))
        XCTAssertNil(ScreenSignal.read("? for shortcuts", kind: .agy))
        let trust = """
        Accessing workspace:
        /private/tmp/agentdeck-agy-fixture
        Do you trust the contents of this project?
        Antigravity CLI requires permission to read, edit, and execute files here.
        > Yes, I trust this folder
          No, exit
          ↑/↓ Navigate · enter Confirm
                                  auto · Claude Sonnet 5.5 · medium
        """
        XCTAssertEqual(ScreenSignal.read(trust, kind: .agy)?.status, .waiting)
        XCTAssertEqual(ScreenSignal.read("Thinking... (Enter/Esc to cancel)", kind: .agy)?.status, .working)
        XCTAssertEqual(ScreenSignal.read("Press esc to interrupt generation.", kind: .agy)?.status, .working)
        XCTAssertEqual(ScreenSignal.read("Permission required\nEnter to select · esc to cancel", kind: .agy)?.status, .waiting)
    }

    func testReadyObservationsSettleAgyToIdleWithoutInventingCompletion() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var pane = Pane(socket: "/tmp/fixture", serverPID: 1, session: "s", window: "0", paneID: "%0", pid: 2, command: "antigravity", directory: "/project", kind: .agy, output: "Thinking... (Enter/Esc to cancel)")
        var monitor = Monitor()
        func scan() -> ScanResult { ScanResult(panes: [pane], errors: [], successfulSockets: [pane.socket], socketCount: 1) }
        _ = monitor.ingest(scan(), events: [], now: start)
        XCTAssertEqual(monitor.records[pane.id]?.status, .working)
        pane.output = "Finished reply\n" + Self.idle
        _ = monitor.ingest(scan(), events: [], now: start.addingTimeInterval(2))
        XCTAssertEqual(monitor.records[pane.id]?.status, .working)
        _ = monitor.ingest(scan(), events: [], now: start.addingTimeInterval(4))
        XCTAssertEqual(monitor.records[pane.id]?.status, .idle)
    }

    func testPreviewRemovesComposerButPreservesQuotesAndFencedExamples() {
        let reply = "Reply\n> This is an actual Markdown quotation."
        XCTAssertEqual(TerminalTelemetry.preview(reply + "\n" + Self.idle, kind: .agy), reply)
        let typed = Self.idle.replacingOccurrences(of: "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)", with: "unfinished draft\n  wrapped draft line")
        XCTAssertEqual(TerminalTelemetry.cleanedOutput(reply + "\n" + typed, kind: .agy), reply)
        let code = "```text\n" + Self.idle.trimmingCharacters(in: .newlines) + "\n```"
        XCTAssertEqual(TerminalTelemetry.cleanedOutput(code + "\n" + Self.idle, kind: .agy), code)
        XCTAssertNil(TerminalTelemetry.context(Self.idle, kind: .agy))
    }
}
