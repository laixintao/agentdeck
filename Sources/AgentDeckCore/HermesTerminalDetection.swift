import Foundation

extension Hermes {
    static func isTerminalCommand(_ command: String) -> Bool {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = tokens.first, !first.contains("/Hermes.app/Contents/") else { return false }
        let executable = URL(fileURLWithPath: first).lastPathComponent.lowercased()
        if isTerminalEntry(first) { return isInteractive(Array(tokens.dropFirst())) }
        if ["node", "bun", "deno"].contains(executable), let index = tokens.indices.dropFirst().first(where: { !tokens[$0].hasPrefix("-") }) {
            return isTerminalEntry(tokens[index]) && isInteractive(Array(tokens.dropFirst(index + 1)))
        }
        guard executable.hasPrefix("python") else { return false }
        var index = 1
        while index < tokens.count {
            let token = tokens[index]
            if token == "-c" {
                // Managed Hermes environments relaunch via this exact runpy
                // wrapper. Parse literals only; never execute inspected code.
                let pieces = command.split(maxSplits: index + 1, whereSeparator: \.isWhitespace)
                guard pieces.count > index + 1 else { return false }
                return isManagedLauncher(String(pieces[index + 1]))
            }
            if token == "-m" {
                guard tokens.indices.contains(index + 1), isTerminalModule(tokens[index + 1]) else { return false }
                return isInteractive(Array(tokens.dropFirst(index + 2)))
            }
            if token == "-W" || token == "-X" { index += 2; continue }
            if token == "--" { index += 1; break }
            if token.hasPrefix("-") { index += 1; continue }
            break
        }
        guard tokens.indices.contains(index), isTerminalEntry(tokens[index]) else { return false }
        return isInteractive(Array(tokens.dropFirst(index + 1)))
    }

    private static func isTerminalEntry(_ value: String) -> Bool {
        let name = URL(fileURLWithPath: value).lastPathComponent.lowercased()
        return ["hermes", "hermes-agent", "hermes-tui"].contains(name)
            || (name == "cli.py" && value.contains("/hermes-agent/"))
            || (name == "main.py" && value.contains("/hermes_cli/"))
            || value.contains("/hermes-agent/ui-tui/")
    }
    private static func isTerminalModule(_ value: String) -> Bool {
        ["hermes_cli", "hermes_cli.main"].contains(value)
    }
    private static func isInteractive(_ arguments: [String]) -> Bool {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--profile" { index += 2; continue }
            if argument.hasPrefix("--profile=") { index += 1; continue }
            // Chat flags (including prompt text) belong to the interactive entry.
            // Do not interpret words inside a prompt as administrative commands.
            if argument.hasPrefix("-") { return !["--help", "-h", "--version"].contains(argument) }
            return !["gateway", "setup", "update", "doctor", "config", "profile", "profiles", "tools", "skills", "plugins", "auth", "status", "version", "venv-sync"].contains(argument)
        }
        return true
    }

    private static func isManagedLauncher(_ code: String) -> Bool {
        let literal = #"(?:'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")"#
        let pattern = #"^import\s+sys,\s*runpy;\s*sys\.path\.insert\(0,\s*"# + literal
            + #"\);\s*sys\.argv\s*=\s*\[("# + literal + #"(?:,\s*"# + literal + #")*)\];\s*runpy\.(run_path|run_module)\(("#
            + literal + #"),\s*run_name=['"]__main__['"](?:,\s*alter_sys=True)?\)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)),
              let argvRange = Range(match.range(at: 1), in: code),
              let methodRange = Range(match.range(at: 2), in: code),
              let targetRange = Range(match.range(at: 3), in: code) else { return false }
        let target = String(code[targetRange].dropFirst().dropLast())
        let validTarget = code[methodRange] == "run_module" ? isTerminalModule(target) : isTerminalEntry(target)
        guard validTarget, let strings = try? NSRegularExpression(pattern: literal) else { return false }
        let argv = String(code[argvRange])
        let arguments = strings.matches(in: argv, range: NSRange(argv.startIndex..., in: argv)).compactMap { match in
            Range(match.range, in: argv).map { String(argv[$0].dropFirst().dropLast()) }
        }
        return isInteractive(Array(arguments.dropFirst()))
    }
}
