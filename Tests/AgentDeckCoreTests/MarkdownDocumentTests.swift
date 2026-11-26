import XCTest
@testable import AgentDeckCore

final class MarkdownDocumentTests: XCTestCase {
    func testInlineMarkdownKeepsAttributesWithoutVisibleDelimiters() throws {
        let text = try XCTUnwrap(MarkdownDocument("**和 Shopee 的差异**：去掉 `toc_domain`，保留 *名称* 和 ~~旧字段~~。[文档](https://example.com)").blocks.first?.text)
        XCTAssertEqual(String(text.characters), "和 Shopee 的差异：去掉 toc_domain，保留 名称 和 旧字段。文档")
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.strikethrough) == true })
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true && String(text[$0.range].characters) == "toc_domain" })
        XCTAssertEqual(text.runs.compactMap(\.link), [URL(string: "https://example.com")!])
    }

    func testHeadingsNestedListsAndQuotesRetainTheirHierarchy() throws {
        let blocks = MarkdownDocument("## 变更\n\n3. 第一项\n4. 第二项\n   - 子项\n\n> 引用 **内容**\n\n---").blocks
        XCTAssertEqual(blocks.map(\.kind), [.header(level: 2), .orderedList, .blockQuote, .thematicBreak])
        let list = blocks[1]
        XCTAssertEqual(list.children.map(\.kind), [.listItem(ordinal: 3), .listItem(ordinal: 4)])
        XCTAssertEqual(list.children[1].children.map(\.kind), [.paragraph, .unorderedList])
        let nestedText = try XCTUnwrap(list.children[1].children.last?.children.first?.children.first?.text)
        XCTAssertEqual(String(nestedText.characters), "子项")
        XCTAssertEqual(String(blocks[2].children[0].text.characters), "引用 内容")
    }

    func testTerminalSoftAndHardLineBreaksRemainLineBreaks() throws {
        let source = "✓ Updated 12 pages\n✓ All links checked  \n› Next command"
        let text = try XCTUnwrap(MarkdownDocument(source).blocks.first?.text)
        XCTAssertEqual(String(text.characters), "✓ Updated 12 pages\n✓ All links checked\n› Next command")
        XCTAssertEqual(MarkdownDocument("first\n\nsecond").blocks.count, 2)
    }

    func testFencedCodePreservesIndentationAndLiteralMarkdownWhileStreaming() throws {
        for closingFence in ["", "\n```"] {
            let block = try XCTUnwrap(MarkdownDocument("```swift\n  let value = \"**literal**\"\n  print(`value`)" + closingFence).blocks.first)
            XCTAssertEqual(block.kind, .codeBlock(languageHint: "swift"))
            XCTAssertEqual(String(block.text.characters), "  let value = \"**literal**\"\n  print(`value`)\n")
            XCTAssertTrue(block.text.runs.allSatisfy { $0.inlinePresentationIntent == nil })
        }
        let unfinished = try XCTUnwrap(MarkdownDocument("正在输出 **未完成").blocks.first)
        XCTAssertEqual(String(unfinished.text.characters), "正在输出 **未完成")
    }

    func testTableRetainsColumnAlignmentAndEmptyCellPositions() throws {
        let table = try XCTUnwrap(MarkdownDocument("| 字段 | 说明 | 数量 |\n| :--- | :---: | ---: |\n| `name` | | 3 |").blocks.first)
        guard case .table(let columns) = table.kind else { return XCTFail("Expected a table") }
        XCTAssertEqual(columns.map(\.alignment), [.left, .center, .right])
        XCTAssertEqual(table.children.map(\.kind), [.tableHeaderRow, .tableRow(rowIndex: 1)])
        XCTAssertEqual(table.children[1].children.map(\.kind), [.tableCell(columnIndex: 0), .tableCell(columnIndex: 2)])
        XCTAssertEqual(String(table.children[1].children[0].text.characters), "name")
    }

    func testEmptyAndPlainOutput() {
        XCTAssertTrue(MarkdownDocument("").blocks.isEmpty)
        let source = "终端启动中…\npath/to/file.swift:42\n❯"
        XCTAssertEqual(MarkdownDocument(source).blocks.map { String($0.text.characters) }.joined(), source)
    }
}
