import XCTest
@testable import AgentDeckCore

final class StableAgentLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func record(_ index: Int) -> AgentRecord {
        AgentRecord(pane: Pane(socket: "/tmp/test", serverPID: 1, session: "s", window: "0", paneID: "%\(index)", pid: index + 100, command: "hermes", directory: "/project", kind: .hermes), now: now)
    }

    func testStatusOutputAndScanOrderNeverMoveExistingCards() {
        var records = [record(1), record(2), record(3)]
        var layout = StableAgentLayout()
        layout.update(records, at: now)
        let original = layout.slots
        for status in AgentStatus.allCases where status != .offline {
            records[0].status = status
            records[0].pane.output += "Updated output\n"
            records[0].pane.title = UUID().uuidString
            layout.update(Array(records.reversed()), at: now)
            XCTAssertEqual(layout.slots, original, status.rawValue)
        }
        // Even a newly discovered ID that sorts before the first card goes last.
        let incoming = record(0)
        layout.update([incoming] + records, at: now)
        XCTAssertEqual(layout.slots, original + [incoming.id])
    }

    func testClosedCardsLeaveGapsAndNewSessionsReuseThemWithoutCompacting() {
        var records = [record(1), record(2), record(3)]
        var layout = StableAgentLayout()
        layout.update(records, at: now)
        records[0].isPresent = false
        records[0].status = .offline
        layout.update(records, at: now)
        XCTAssertEqual(layout.slots, [nil, records[1].id, records[2].id])
        let incoming = record(4)
        layout.update(records + [incoming], at: now)
        XCTAssertEqual(layout.slots, [incoming.id, records[1].id, records[2].id])
        layout.update([incoming, records[1]], at: now)
        XCTAssertEqual(layout.slots, [incoming.id, records[1].id, nil], "Keep the panel extent when a trailing session closes")
        layout.update([], at: now)
        XCTAssertTrue(layout.slots.isEmpty)
    }

    func testQuietHermesKeepsItsSlotUntilItBecomesVisibleAgain() {
        var quiet = record(1)
        quiet.pane.hermesSession = HermesSessionReference(controlHome: "/profile", profileID: "/profile", sessionID: "gui")
        quiet.pane.lastInteractionAt = now
        let terminal = record(2)
        var layout = StableAgentLayout()
        layout.update([quiet, terminal], at: now)
        let original = layout.slots
        XCTAssertFalse(quiet.isVisible(at: now.addingTimeInterval(601)))
        layout.update([terminal, quiet], at: now.addingTimeInterval(601))
        XCTAssertEqual(layout.slots, original)
        let incoming = record(0)
        layout.update([incoming, terminal, quiet], at: now.addingTimeInterval(601))
        XCTAssertEqual(layout.slots, original + [incoming.id], "Hidden sessions reserve their original position")
        quiet.pane.lastInteractionAt = now.addingTimeInterval(602)
        layout.update([quiet, terminal, incoming], at: now.addingTimeInterval(602))
        XCTAssertEqual(layout.slots, original + [incoming.id])
    }
}
