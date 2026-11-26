import XCTest
@testable import AgentDeckCore

final class TerminalLivenessTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func pane(_ output: String, kind: AgentKind = .hermes) -> Pane {
        Pane(socket: "/tmp/liveness", serverPID: 1, session: "s", window: "1", paneID: "%1", pid: 2, command: kind.rawValue, directory: "/project", kind: kind, output: output)
    }
    func scan(_ pane: Pane) -> ScanResult {
        ScanResult(panes: [pane], errors: [], successfulSockets: [pane.socket], socketCount: 1)
    }
    func idleFooter(_ clock: String) -> String {
        "Reply\n─ 1m43s · ran 1 script · 4:13 PM\n──── Session ─\n❯ Draft a reply to the last email in my inbox\n────────\n ☤ gpt-6 · 35% · ✓ \(clock) · / commands · @ files · ! shell"
    }
    let busy = "── ⠇ cogitating... · 6m ─── Session ─\n☤ ❯ type to redirect this turn · Tab queues it for after\n──────\n☤ gpt-6 · enter interrupt · tab queue · ctrl+c stop"

    func testHermesIdleClockDoesNotKeepFinishedTurnRunning() {
        var monitor = Monitor(), p = pane(busy)
        _ = monitor.ingest(scan(p), events: [], now: start)
        XCTAssertEqual(monitor.records[p.id]?.status, .working)
        for (seconds, clock) in [(2.0, "1s"), (4, "3s"), (60, "1m"), (86400, "1d")] {
            p.output = idleFooter(clock)
            _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(seconds))
            XCTAssertEqual(monitor.records[p.id]?.status, seconds == 2 ? .working : .idle)
        }
        p.output = busy
        _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(86402))
        XCTAssertEqual(monitor.records[p.id]?.status, .working)
    }

    func testHermesIdleEditorOverridesHistoricalWaitingOrBusyProse() {
        let output = idleFooter("17h")
        for old in ["Do you want to proceed?", "Press esc to interrupt generation."] {
            XCTAssertEqual(ScreenSignal.read(old + "\n" + output, kind: .hermes)?.status, .idle)
        }
        XCTAssertEqual(ScreenSignal.read(busy, kind: .hermes)?.status, .working)
    }

    func testFreshInputAndTransientReadyOrFailedCaptureDoNotSettleRunningTurn() {
        var monitor = Monitor(), p = pane(idleFooter("1h"))
        _ = monitor.ingest(scan(p), events: [], now: start)
        monitor.sentInput(p.id, now: start)
        for second in [1.0, 3.0] {
            _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(second))
            XCTAssertEqual(monitor.records[p.id]?.status, .working)
        }
        p.captureOK = false
        _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(5))
        p.captureOK = true
        _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(6))
        XCTAssertEqual(monitor.records[p.id]?.status, .working)
        _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(8))
        XCTAssertEqual(monitor.records[p.id]?.status, .idle)
        XCTAssertNil(monitor.records[p.id]?.inputSentAt)
    }

    func testIdleObservationDoesNotInventOrEraseCompletion() {
        for kind in [AgentKind.codex, .claude, .hermes] {
            var monitor = Monitor(), p = pane("Working (esc to interrupt)", kind: kind)
            _ = monitor.ingest(scan(p), events: [], now: start)
            p.output = kind == .codex ? "› Ask Codex to do anything" : "❯ Type a message"
            for second in [2.0, 4.0] { _ = monitor.ingest(scan(p), events: [], now: start.addingTimeInterval(second)) }
            XCTAssertEqual(monitor.records[p.id]?.status, .idle)
            let event = AgentEvent(paneKey: p.id, date: start.addingTimeInterval(5), status: .completed, summary: "Done")
            for second in [5.0, 10.0, 60.0] { _ = monitor.ingest(scan(p), events: [event], now: start.addingTimeInterval(second)) }
            XCTAssertEqual(monitor.records[p.id]?.status, .completed)
        }
    }
}
