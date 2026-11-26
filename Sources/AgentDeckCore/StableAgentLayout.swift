import Foundation

/// Slots belong to sessions, never to their current status or scan order.
public struct StableAgentLayout: Sendable {
    public private(set) var slots: [String?] = []
    public init() {}

    public mutating func update(_ records: [AgentRecord], at now: Date) {
        let present = Set(records.filter { $0.isPresent && $0.status != .offline }.map(\.id))
        for index in slots.indices {
            if let id = slots[index], !present.contains(id) { slots[index] = nil }
        }
        let assigned = Set(slots.compactMap { $0 })
        let incoming = records.filter { $0.isVisible(at: now) && !assigned.contains($0.id) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        for record in incoming {
            if let index = slots.firstIndex(of: nil) { slots[index] = record.id }
            else { slots.append(record.id) }
        }
        // Keep gaps and the grid's extent while other sessions remain. A quiet
        // Hermes session retains its slot even while hidden by the idle timeout.
        if present.isEmpty { slots.removeAll() }
    }
}
