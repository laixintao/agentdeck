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
        guard value.utf8.count < 32_768 else { return nil }
        if value.hasPrefix("{") {
            guard let layout = try? JSONDecoder().decode(LayoutV2.self, from: Data(value.utf8)) else { return nil }
            return layout.windowLayout(zoomed: zoomed)
        }
        guard let header = try? NSRegularExpression(pattern: #"^[0-9a-fA-F]+,(\d+)x(\d+),(\d+),(\d+)"#),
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

// tmux 3.8 emits a versioned JSON tree. Its "I" field is the stable pane ID,
// while the lowercase "i" is only the pane's index within this window.
private struct LayoutV2: Decodable {
    let version: Int
    let root: Cell
    enum CodingKeys: String, CodingKey { case version = "V", root = "L" }

    struct Cell: Decodable {
        let type: String
        let width, height, x, y: Int32
        let id: String?
        let children: [Cell]?
        enum CodingKeys: String, CodingKey {
            case type = "t", width = "w", height = "h", x, y, id = "I", children = "c"
        }
    }

    func windowLayout(zoomed: Bool) -> TerminalWindowLayout? {
        guard version == 2, root.width > 0, root.height > 0 else { return nil }
        var pending = [root], ids = Set<String>()
        var panes = [TerminalWindowLayout.Region]()
        while let cell = pending.popLast() {
            switch cell.type {
            case "h", "v":
                guard let children = cell.children, !children.isEmpty else { return nil }
                pending.append(contentsOf: children.reversed())
            case "p":
                guard let id = cell.id, id.hasPrefix("%"), UInt32(id.dropFirst()) != nil,
                      ids.insert(id).inserted, cell.width > 0, cell.height > 0 else { return nil }
                let x = Int(cell.x) - Int(root.x), y = Int(cell.y) - Int(root.y)
                guard x >= 0, y >= 0, x + Int(cell.width) <= Int(root.width),
                      y + Int(cell.height) <= Int(root.height) else { return nil }
                panes.append(.init(id: id, x: x, y: y, width: Int(cell.width), height: Int(cell.height)))
            default:
                return nil
            }
        }
        return TerminalWindowLayout(width: Int(root.width), height: Int(root.height), panes: panes, zoomed: zoomed)
    }
}
