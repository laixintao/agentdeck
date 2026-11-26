import XCTest
@testable import AgentDeckCore

final class TerminalPreviewTests: XCTestCase {
    func testHermesCompletedTurnOnlyShowsTheReply() {
        let reply = "已检查全部工单。\n\n仍待分配（3 项）：\n  DnsLanVip 2×/32\n  EipWanVip 原 /29\n  VgwLan /19\n\n表头说明已同步改为“6 项已分配、3 项待分配”。"
        let output = reply + """

        ────────────────────────────────────────

        ─ 1m43s · ran 1 script · called 2 tools · 4:13 PM
        ───────────────── 申请 aicops2 IPAM L3 网段 ─
        ❯ Draft a reply to the last email in my inbox
        ────────────────────────────────────────
         ☤ claude-fable-5 · ~353K/1M · ~35% · / commands · @ files · ! shell
        """
        XCTAssertEqual(TerminalTelemetry.preview(output), reply)
        XCTAssertEqual(TerminalTelemetry.cleanedOutput(output), reply)
        XCTAssertEqual(TerminalTelemetry.work(output, kind: .hermes), "表头说明已同步改为“6 项已分配、3 项待分配”。")
    }

    func testWorkingAndInterruptedFootersKeepActualExecutionOutput() {
        let working = """
        🌐 Browser 检查申请结果  1.1s
        ── ⠇ ヽ(>∀<☆)☆ cogitating... · 6m · ↓ 20.2k tok ───── 查看机器分配情况 ─
        ☤ ❯ type to redirect this turn · Tab queues it for after
        ────────────────────────────────────────
         ☤ claude-fable-5 · 243K/1M · 24% · enter interrupt · tab queue · ctrl+c stop
        """
        XCTAssertEqual(TerminalTelemetry.preview(working), "🌐 Browser 检查申请结果  1.1s")
        for summary in ["─ 2.0s · 4:11 PM", "— 1m43s · ran 1 script · called 2 tools · 16:13", "─ 1h 2m 3s · 4:13 pm"] {
            let interrupted = "Operation interrupted: waiting for model response.\n\(summary)\n❯ Type / to browse commands, or Ctrl+P for the palette"
            XCTAssertEqual(TerminalTelemetry.preview(interrupted), "Operation interrupted: waiting for model response.")
        }
        for prompt in ["❯", "❯ Draft a reply", "› Ask Codex to do anything", "You ❯ hello", "You › hello", "Hermes ❯ hello"] {
            XCTAssertEqual(TerminalTelemetry.preview("Reply\n" + prompt), "Reply")
        }
    }

    func testFilteringPreservesReplyFormattingAndLiteralPromptExamples() {
        let reply = """
        ## 结果

        1. 已完成
           - 保留缩进

        | 字段 | 说明 |
        | --- | --- |
        | count | 3 |

        ---
        耗时 1m43s，调用了 2 个工具。

        ```text
          ❯ Example prompt
          ─ 1m43s · called 2 tools · 4:13 PM

          ───── Example title ─
        ```
        """
        XCTAssertEqual(TerminalTelemetry.preview(reply + "\n❯ Actual input"), reply)
        XCTAssertEqual(TerminalTelemetry.cleanedOutput(reply + "\n❯ Actual input"), reply)
    }
}
