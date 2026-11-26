import XCTest
@testable import AgentDeckCore

final class HermesTerminalTests: XCTestCase {
    func testPythonScriptsModulesAndManagedLaunchersAreDetected() {
        let prefix = "python3 -E -I -c import sys, runpy; sys.path.insert(0, '/opt/hermes-agent'); sys.argv = "
        for command in [
            "hermes", "/usr/local/bin/hermes --profile work chat",
            "python3 -E /opt/bin/hermes", "python3 -X utf8 -W ignore /opt/hermes-agent/cli.py",
            "python3 -m hermes_cli.main --profile work chat", "python3 -m hermes_cli",
            "node /opt/hermes-agent/ui-tui/dist/cli.js",
            prefix + "['/opt/bin/hermes']; runpy.run_path('/opt/bin/hermes', run_name='__main__')",
            prefix + "['/opt/bin/hermes', '--profile', 'work', 'chat']; runpy.run_module('hermes_cli.main', run_name='__main__', alter_sys=True)",
            prefix + "['/opt/bin/hermes', '-q', 'what is a gateway?']; runpy.run_path('/opt/bin/hermes', run_name='__main__')"
        ] { XCTAssertEqual(AgentKind.detect(command), .hermes, command) }
    }
    func testBackgroundServicesAndMentionedNamesAreNotTerminalAgents() {
        let prefix = "python3 -E -I -c import sys, runpy; sys.path.insert(0, '/opt/hermes-agent'); sys.argv = "
        for command in [
            "hermes gateway run", "hermes --profile work gateway run --quiet --idle-exit",
            "python3 -m hermes_cli.main --profile default gateway run --quiet --idle-exit",
            "python3 -m hermes_cli.venv_sync --check", "hermes update", "hermes --help",
            "vim /opt/bin/hermes", "rg hermes-cli README.md", "python3 -c print('hermes')",
            "python3 -c print(\"runpy.run_path('/opt/bin/hermes', run_name='__main__')\")",
            "python3 -c print('/opt/hermes-agent/cli.py')", "/Applications/Hermes.app/Contents/MacOS/Hermes",
            prefix + "['/opt/bin/hermes', '--profile', 'default', 'gateway', 'run']; runpy.run_path('/opt/bin/hermes', run_name='__main__')",
            prefix + "['/opt/bin/hermes']; runpy.run_path('/tmp/unrelated.py', run_name='__main__')"
        ] { XCTAssertNil(AgentKind.detect(command), command) }
    }
    func testManagedLauncherCanBeAttributedToItsTmuxShell() throws {
        let command = "python3 -E -I -c import sys, runpy; sys.path.insert(0, '/opt/hermes-agent'); sys.argv = ['/opt/bin/hermes']; runpy.run_path('/opt/bin/hermes', run_name='__main__')"
        let processes = ProcessEntry.parse("100 1 zsh\n101 100 \(command)\n102 1 python3 -m hermes_cli.main gateway run")
        let row = ["1", "work", "0", "%1", "100", "python3.14", "/project", "", "", "0", "", ""].joined(separator: Tmux.separator)
        let pane = try XCTUnwrap(Tmux.parse(row, socket: "/tmp/fixture", processes: processes, tracked: [:]))
        XCTAssertEqual(pane.kind, .hermes)
        XCTAssertTrue(pane.agentRunning)
        XCTAssertNil(pane.hermesSession, "Terminal controls must use tmux, not the GUI gateway")
        XCTAssertEqual(ProcessEntry.interactiveAgent(root: pane.pid, kind: .hermes, entries: processes)?.pid, 101)
        XCTAssertNil(ProcessEntry.agent(root: 102, entries: processes))
    }
    func testHermesFooterProvidesContextWithoutReadingCacheHitRate() throws {
        let footer = " ☤ gpt-6-astra · ~27.6K/272K · [█░░░░░░░░░] ~10% · ◎ 77.3% · ◷ 10.7s · ↑ 14 t/s"
        let usage = try XCTUnwrap(TerminalTelemetry.context(footer, kind: .hermes))
        XCTAssertEqual(usage.used, 27600)
        XCTAssertEqual(usage.capacity, 272000)
        XCTAssertTrue(usage.source.contains("估算"))
        XCTAssertNil(TerminalTelemetry.context(footer, kind: .codex))
        XCTAssertNil(TerminalTelemetry.context("Transfer: 27.6K/272K · 10%", kind: .hermes))
        XCTAssertNil(TerminalTelemetry.context("☤ gpt-6 · -- · ◎ 77.3%", kind: .hermes))
        XCTAssertEqual(TerminalTelemetry.preview("Task output\n" + footer), "Task output")
    }
    func testHermesPromptIsIdleButDoesNotInventCompletion() {
        let output = "❯ Type / to browse commands, or Ctrl+P for the palette\n────────────────\n☤ gpt-6 · 1K/200K · 1%"
        var pane = Pane(socket: "/tmp/test", serverPID: 1, session: "s", window: "0", paneID: "%0", pid: 2, command: "python3", directory: "/project", kind: .hermes, output: output)
        XCTAssertEqual(ScreenSignal.read(pane)?.status, .idle)
        var monitor = Monitor()
        _ = monitor.ingest(ScanResult(panes: [pane], errors: [], successfulSockets: [], socketCount: 1), events: [])
        monitor.sentInput(pane.id)
        pane.output = "Latest reply\n" + output
        _ = monitor.ingest(ScanResult(panes: [pane], errors: [], successfulSockets: [], socketCount: 1), events: [])
        XCTAssertEqual(monitor.records[pane.id]?.status, .working, "Only lifecycle events can confirm completion")
    }
}
