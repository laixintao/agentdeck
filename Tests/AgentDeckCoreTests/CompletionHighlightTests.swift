import XCTest
@testable import AgentDeckCore

final class CompletionHighlightTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func pane() -> Pane {
        Pane(socket: "/tmp/completion-highlight", serverPID: 1, session: "test", window: "0", paneID: "%0", pid: 2, command: "codex", directory: "/tmp", kind: .codex, output: "› prompt")
    }
    private func scan(_ pane: Pane) -> ScanResult {
        ScanResult(panes: [pane], errors: [], successfulSockets: [pane.socket], socketCount: 1)
    }

    func testCompletionFadesWithoutChangingTaskStatusOrRestartingOnPoll() {
        var monitor = Monitor()
        var pane = pane()
        let done = AgentEvent(paneKey: pane.id, date: start, status: .completed, summary: "Done")
        _ = monitor.ingest(scan(pane), events: [done], now: start)
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: start), 1)
        pane.output += "\nTrailing output"
        _ = monitor.ingest(scan(pane), events: [done], now: start.addingTimeInterval(60))
        let record = monitor.records[pane.id]!
        XCTAssertEqual(record.completedAt, start)
        XCTAssertEqual(record.completionHighlight(at: start.addingTimeInterval(60)), 0.5)
        XCTAssertEqual(record.completionHighlight(at: start.addingTimeInterval(120)), 0)
        XCTAssertEqual(record.completionHighlight(at: start.addingTimeInterval(600)), 0)
        XCTAssertEqual(record.status, .completed)
    }

    func testHistoricalCompletionDoesNotFlashAsNewAfterDiscovery() {
        var monitor = Monitor()
        let pane = pane()
        let done = AgentEvent(paneKey: pane.id, date: start, status: .completed, summary: "Done")
        _ = monitor.ingest(scan(pane), events: [done], now: start.addingTimeInterval(300))
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: start.addingTimeInterval(300)), 0)
    }

    func testNewWorkAndQuestionsRemoveTheCompletionHighlightImmediately() {
        var monitor = Monitor()
        var pane = pane()
        let done = AgentEvent(paneKey: pane.id, date: start, status: .completed, summary: "Done")
        _ = monitor.ingest(scan(pane), events: [done], now: start)
        monitor.sentInput(pane.id, now: start.addingTimeInterval(5))
        XCTAssertEqual(monitor.records[pane.id]?.status, .working)
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: start.addingTimeInterval(5)), 0)
        pane.output = "Do you want to proceed?"
        _ = monitor.ingest(scan(pane), events: [done], now: start.addingTimeInterval(6))
        XCTAssertEqual(monitor.records[pane.id]?.status, .waiting)
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: start.addingTimeInterval(6)), 0)
    }

    func testNewCompletionRestartsFadeEvenIfWorkingWasBetweenPolls() {
        var monitor = Monitor()
        let pane = pane()
        let old = AgentEvent(paneKey: pane.id, date: start, status: .completed, summary: "First")
        _ = monitor.ingest(scan(pane), events: [old], now: start)
        let now = start.addingTimeInterval(100)
        let next = AgentEvent(paneKey: pane.id, date: now, status: .completed, summary: "Second")
        _ = monitor.ingest(scan(pane), events: [next], now: now)
        XCTAssertEqual(monitor.records[pane.id]?.completedAt, now)
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: now), 1)
    }

    func testGatewayHistoryAndCompletionWithoutEventsUseKnownTimestamps() {
        var record = AgentRecord(pane: pane(), now: start)
        XCTAssertEqual(record.completionHighlight(at: start), 0)
        record.status = .completed
        XCTAssertEqual(record.completionHighlight(at: start.addingTimeInterval(30)), 0.75)
        XCTAssertEqual(record.completionHighlight(at: start.addingTimeInterval(-5)), 1)
        record.pane.hermesSession = HermesSessionReference(controlHome: "/tmp", profileID: "test", sessionID: "gui")
        record.pane.lastInteractionAt = start.addingTimeInterval(-300)
        XCTAssertEqual(record.completionHighlight(at: start), 0)
    }

    func testSuccessfulExitAfterNewWorkDoesNotReuseAnOldCompletionEvent() {
        var monitor = Monitor()
        var pane = pane()
        let old = AgentEvent(paneKey: pane.id, date: start, status: .completed, summary: "Earlier turn")
        _ = monitor.ingest(scan(pane), events: [old], now: start)
        monitor.sentInput(pane.id, now: start.addingTimeInterval(200))
        pane.dead = true
        pane.exitCode = 0
        let now = start.addingTimeInterval(210)
        _ = monitor.ingest(scan(pane), events: [old], now: now)
        XCTAssertEqual(monitor.records[pane.id]?.status, .completed)
        XCTAssertEqual(monitor.records[pane.id]?.completionHighlight(at: now), 1)
    }
}
