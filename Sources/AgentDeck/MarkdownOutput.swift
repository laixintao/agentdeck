import SwiftUI
import AgentDeckCore

struct MarkdownOutput: View, Equatable {
    let output: String
    var fontSize: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkdownDocument(output).blocks) { block in
                MarkdownBlock(block: block, fontSize: fontSize)
            }
        }
        .font(.system(size: fontSize, design: .monospaced))
        .lineSpacing(4)
        .textSelection(.enabled)
        .tint(DeckTheme.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlock: View {
    let block: MarkdownDocument.Block
    let fontSize: CGFloat

    @ViewBuilder var body: some View {
        switch block.kind {
        case .header(let level):
            inline(block.text)
                .font(.system(size: fontSize + CGFloat(max(1, 5 - level)) * 2, weight: .semibold))
                .foregroundStyle(DeckTheme.text)
                .padding(.top, 3)
        case .orderedList:
            list(ordered: true)
        case .unorderedList:
            list(ordered: false)
        case .listItem:
            children
        case .blockQuote:
            children
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(DeckTheme.accent.opacity(0.5)).frame(width: 2) }
        case .codeBlock(let language):
            VStack(alignment: .leading, spacing: 6) {
                if let language, !language.isEmpty {
                    Text(language).font(.system(size: max(9, fontSize - 2))).foregroundStyle(DeckTheme.muted)
                }
                ScrollView(.horizontal) {
                    Text(codeText)
                        .font(.system(size: fontSize, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(.bottom, 2)
                }.scrollIndicators(.never)
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(DeckTheme.panel.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
        case .thematicBreak:
            Rectangle().fill(DeckTheme.line).frame(height: 1).padding(.vertical, 4)
        case .table(let columns):
            table(columns: columns)
        default:
            inline(block.text)
        }
    }

    private var children: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(block.children) { child in MarkdownBlock(block: child, fontSize: fontSize) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var codeText: String {
        let text = String(block.text.characters)
        // The parser terminates code blocks with a newline. Remove just that
        // terminator, preserving intentional blank lines inside the code.
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    private func inline(_ text: AttributedString) -> some View {
        var styled = text
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            styled[run.range].font = .system(size: fontSize, design: .monospaced)
            styled[run.range].foregroundColor = DeckTheme.accent
        }
        return Text(styled).fixedSize(horizontal: false, vertical: true)
    }

    private func list(ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(block.children) { item in
                HStack(alignment: .top, spacing: 5) {
                    if case .listItem(let ordinal) = item.kind {
                        Text(ordered ? "\(ordinal)." : "•")
                            .foregroundStyle(DeckTheme.muted)
                            .frame(minWidth: fontSize * 1.6, alignment: .trailing)
                    }
                    MarkdownBlock(block: item, fontSize: fontSize)
                }
            }
        }
    }

    private func table(columns: [PresentationIntent.TableColumn]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(block.children) { row in
                    let isHeader = row.kind == .tableHeaderRow
                    GridRow {
                        ForEach(columns.indices, id: \.self) { index in
                            let cell = row.children.first { $0.kind == .tableCell(columnIndex: index) }
                            inline(cell?.text ?? AttributedString(" "))
                                .fontWeight(isHeader ? .semibold : .regular)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: alignment(columns[index]))
                                .background(isHeader ? DeckTheme.panel : Color.clear)
                                .overlay(alignment: .bottom) { Rectangle().fill(DeckTheme.line).frame(height: 1) }
                                .gridColumnAlignment(alignment(columns[index]).horizontal)
                        }
                    }
                }
            }.fixedSize(horizontal: true, vertical: false)
        }.scrollIndicators(.never)
    }

    private func alignment(_ column: PresentationIntent.TableColumn) -> Alignment {
        switch column.alignment {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }
}
