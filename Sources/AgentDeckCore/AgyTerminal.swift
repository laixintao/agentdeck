import Foundation

enum AgyTerminal {
    static func isInteractiveCommand(_ command: String) -> Bool {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = tokens.first, !first.lowercased().contains(".app/contents/") else { return false }
        let executable = URL(fileURLWithPath: first).lastPathComponent.lowercased()
        var index = 1
        if ["bash", "sh", "zsh"].contains(executable) {
            // Homebrew's agy wrapper execs the native antigravity binary.
            guard tokens.count > 1, URL(fileURLWithPath: tokens[1]).lastPathComponent == "agy" else { return false }
            index = 2
        } else if !["agy", "antigravity"].contains(executable) { return false }
        let commands: Set<String> = ["acp", "agent", "agents", "changelog", "help", "install", "mcp", "mic-serve", "models", "plugin", "plugins", "remote-control", "update", "version"]
        let valueFlags: Set<String> = ["--agent", "--model", "--effort", "--conversation", "-r", "--resume", "--project", "--new-project", "--add-dir", "--settings", "--log-file", "--mode"]
        while index < tokens.count {
            let argument = tokens[index]
            let flag = String(argument.split(separator: "=", maxSplits: 1).first ?? "")
            if ["--help", "-h", "--version", "-v", "--print", "--prompt", "-p", "--input-format", "--output-format", "--print-timeout"].contains(flag) { return false }
            // ps doesn't retain argv quoting. Everything after the interactive
            // prompt can be user text, including words such as update or mcp.
            if ["-i", "--prompt-interactive"].contains(flag) { return true }
            if valueFlags.contains(flag) { index += argument.contains("=") ? 1 : 2; continue }
            if argument == "--" { return true }
            if !argument.hasPrefix("-") { return !commands.contains(argument) }
            index += 1
        }
        return true
    }

    static func signal(_ lines: [String]) -> ScreenSignal? {
        let footer = lines.suffix(6).joined(separator: "\n")
        // Current dialog navigation wins over generic cancellation hints. This
        // covers workspace trust and approval/selection overlays, not old prose.
        if (footer.contains("navigate") && footer.contains("enter confirm"))
            || ((footer.contains("enter to select") || footer.contains("enter to confirm")) && footer.contains("esc")) {
            return ScreenSignal(status: .waiting, reason: "Antigravity 等待选择或批准 · 当前弹窗")
        }
        if lines.suffix(8).contains(where: { $0.contains("(enter/esc to cancel)") || $0 == "press esc to interrupt generation." || $0.hasPrefix("esc to cancel") }) {
            return ScreenSignal(status: .working, reason: "Antigravity 正在处理任务 · 当前执行提示")
        }
        if inputRows(lines) != nil {
            return ScreenSignal(status: .idle, reason: "Antigravity 输入框已就绪 · 当前页脚")
        }
        if lines.suffix(6).contains(where: { $0.contains("waiting for your approval") || $0.contains("[y/n]") || $0.contains("[y/n]:") }) {
            return ScreenSignal(status: .waiting, reason: "Antigravity 等待批准 · 当前提示")
        }
        return nil
    }

    // Only remove the bordered live composer next to the shortcut footer. A
    // Markdown blockquote or an earlier > line in a reply remains content.
    static func inputRows(_ lines: [String]) -> ClosedRange<Int>? {
        let nonempty = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard let footer = nonempty.last, lines[footer].trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("? for shortcuts") else { return nil }
        let rules = nonempty.filter { $0 < footer && isRule(lines[$0]) }
        guard rules.count >= 2, let end = rules.last else { return nil }
        let start = rules[rules.count - 2]
        guard nonempty.filter({ $0 > end && $0 < footer }).isEmpty,
              (start + 1..<end).contains(where: { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix(">") }) else { return nil }
        return start...end
    }

    private static func isRule(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.count >= 3 && text.allSatisfy { $0 == "─" }
    }
}
