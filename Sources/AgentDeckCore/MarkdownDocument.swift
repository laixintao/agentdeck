import Foundation

/// Keeps Markdown's block hierarchy separate from its inline attributes so views
/// can lay out lists, code and tables without losing the terminal's line breaks.
public struct MarkdownDocument {
    public struct Block: Identifiable {
        public let id: Int
        public let kind: PresentationIntent.Kind
        public var text: AttributedString = AttributedString()
        public var children: [Block] = []

        fileprivate mutating func append(_ text: AttributedString, path: ArraySlice<PresentationIntent.IntentType>) {
            guard let component = path.first else { self.text.append(text); return }
            if children.last?.id != component.identity {
                children.append(Block(id: component.identity, kind: component.kind))
            }
            children[children.count - 1].append(text, path: path.dropFirst())
        }
    }

    public let blocks: [Block]

    public init(_ source: String) {
        guard !source.isEmpty else { blocks = []; return }
        guard let parsed = try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible
        )) else {
            blocks = [Block(id: 0, kind: .paragraph, text: AttributedString(source))]
            return
        }

        var root = Block(id: -1, kind: .paragraph)
        for run in parsed.runs {
            var text = AttributedString(parsed[run.range])
            if run.inlinePresentationIntent?.contains(.softBreak) == true {
                // CommonMark folds soft breaks into spaces; terminal output must
                // retain them, including log lines and already-wrapped text.
                text = AttributedString("\n", attributes: run.attributes)
            }
            text.presentationIntent = nil
            text.inlinePresentationIntent?.remove(.softBreak)
            if let intent = run.presentationIntent {
                root.append(text, path: Array(intent.components.reversed())[...])
            } else {
                if root.children.last?.id != 0 { root.children.append(Block(id: 0, kind: .paragraph)) }
                root.children[root.children.count - 1].text.append(text)
            }
        }
        blocks = root.children.isEmpty
            ? [Block(id: 0, kind: .paragraph, text: AttributedString(source))]
            : root.children
    }
}
