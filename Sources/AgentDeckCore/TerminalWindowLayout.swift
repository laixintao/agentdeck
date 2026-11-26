import Foundation

public struct TerminalWindowLayout: Codable, Equatable, Sendable {
    public struct Region: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int
    }
    public var width: Int
    public var height: Int
    public var panes: [Region]
    public var zoomed: Bool

    // window_layout describes the original splits even while a pane is zoomed.
    // Leaf cells carry the numeric pane ID; containers have { or [ instead.
    public static func parse(_ value: String, zoomed: Bool = false) -> Self? {
        guard value.count < 32_768,
              let header = try? NSRegularExpression(pattern: #"^[0-9a-fA-F]+,(\d+)x(\d+),(\d+),(\d+)"#),
              let root = header.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        func numbers(_ match: NSTextCheckingResult) -> [Int] {
            (1..<match.numberOfRanges).compactMap { index in
                Range(match.range(at: index), in: value).flatMap { Int(value[$0]) }
            }
        }
        let size = numbers(root)
        guard size.count == 4, size[0] > 0, size[1] > 0,
              let leaves = try? NSRegularExpression(pattern: #"(\d+)x(\d+),(\d+),(\d+),(\d+)(?=[,\]}]|$)"#) else { return nil }
        var panes = [Region]()
        for match in leaves.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
            let n = numbers(match)
            guard n.count == 5, n[0] > 0, n[1] > 0, n[2] >= size[2], n[3] >= size[3] else { return nil }
            let x = n[2] - size[2], y = n[3] - size[3]
            guard x < size[0], y < size[1], n[0] <= size[0] - x, n[1] <= size[1] - y else { return nil }
            panes.append(Region(id: "%\(n[4])", x: x, y: y, width: n[0], height: n[1]))
        }
        guard !panes.isEmpty, Set(panes.map(\.id)).count == panes.count else { return nil }
        return Self(width: size[0], height: size[1], panes: panes, zoomed: zoomed)
    }
}
