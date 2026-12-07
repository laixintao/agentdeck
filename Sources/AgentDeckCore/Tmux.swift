import Foundation
import Darwin

public struct ScanResult: Sendable {
    public var panes: [Pane]
    public var errors: [String]
    public var successfulSockets: Set<String>
    public var socketCount: Int
    public init(panes: [Pane], errors: [String], successfulSockets: Set<String>, socketCount: Int) {
        self.panes = panes; self.errors = errors; self.successfulSockets = successfulSockets; self.socketCount = socketCount
    }
}

public struct ProcessEntry: Sendable {
    public var pid: Int
    public var parent: Int
    public var command: String
    public static func parse(_ text: String) -> [Self] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3, let pid = Int(parts[0]), let parent = Int(parts[1]) else { return nil }
            return Self(pid: pid, parent: parent, command: String(parts[2]))
        }
    }
    public static func agent(root: Int, entries: [Self]) -> AgentKind? {
        var pending = [root], seen = Set<Int>()
        for _ in 0..<12 {
            if pending.isEmpty { break }
            var next = [Int]()
            for pid in pending where seen.insert(pid).inserted {
                if let entry = entries.first(where: { $0.pid == pid }), let kind = AgentKind.detect(entry.command) { return kind }
                next += entries.filter { $0.parent == pid }.map(\.pid)
            }
            pending = next
        }
        return nil
    }
    public static func descendants(root: Int, entries: [Self]) -> [Self] {
        var ids: Set<Int> = [root]
        for _ in 0..<12 {
            let next = ids.union(entries.filter { ids.contains($0.parent) }.map(\.pid))
            if next == ids { break }; ids = next
        }
        return entries.filter { ids.contains($0.pid) }
    }
}

public struct Tmux: Sendable {
    public var executable: String
    public init(executable: String? = nil) { self.executable = executable ?? Command.find("tmux") ?? "/opt/homebrew/bin/tmux" }
    public static let separator = "\u{1f}"
    // tmux 3.8 clears pane_pid on exit. Managed panes retain their root PID as
    // an option. A dead pane discovered without one has no signalable process.
    static let rootPIDFormat = "#{?pane_pid,#{pane_pid},#{?pane_dead,#{?@agentdeck_root_pid,#{@agentdeck_root_pid},-1},}}"
    public static let format = ["#{pid}", "#{session_name}", "#{window_index}", "#{pane_id}", rootPIDFormat, "#{pane_current_command}", "#{pane_current_path}", "#{@agentdeck_title}", "#{@agentdeck_kind}", "#{pane_dead}", "#{pane_dead_status}", "#{pane_title}", "#{window_name}", "#{window_layout}", "#{window_zoomed_flag}", "#{pane_index}"].joined(separator: separator)

    public static func canonicalSocket(_ path: String) -> String {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        var ancestor = url.standardizedFileURL
        var missing = [String]()
        while true {
            if let resolved = realpath(ancestor.path, nil) {
                defer { free(resolved) }
                let root = URL(fileURLWithPath: String(cString: resolved))
                return missing.reversed().reduce(root) { $0.appendingPathComponent($1) }.path
            }
            guard ancestor.path != "/" else { break }
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        return url.standardizedFileURL.path
    }

    public static func sockets(extra: [String] = []) -> [String] {
        let fm = FileManager.default
        var paths = Set(extra.filter { !$0.isEmpty }.map(canonicalSocket))
        let bases = Set(["/private/tmp", "/tmp", ProcessInfo.processInfo.environment["TMUX_TMPDIR"] ?? "/tmp"])
        for base in bases {
            let directory = URL(fileURLWithPath: base).appendingPathComponent("tmux-\(getuid())").resolvingSymlinksInPath()
            for url in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
                if let attrs = try? fm.attributesOfItem(atPath: url.path), attrs[.type] as? FileAttributeType == .typeSocket { paths.insert(canonicalSocket(url.path)) }
            }
        }
        if let env = ProcessInfo.processInfo.environment["TMUX"], let socket = socketFromEnvironment(env) { paths.insert(canonicalSocket(socket)) }
        return paths.sorted()
    }
    public static func socketFromEnvironment(_ value: String) -> String? {
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return parts.dropLast(2).joined(separator: ",")
    }
    public func call(_ args: [String], socket: String, timeout: TimeInterval = 5, input: Data? = nil) throws -> String {
        // Finder/launchd supplies no UTF-8 locale. Without -u, tmux replaces
        // both our field separator and non-ASCII output with underscores.
        let result = try Command.run(executable, ["-u", "-S", socket] + args, timeout: timeout, input: input)
        guard result.status == 0 else { throw DeckError.message(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return result.stdout
    }
    public static func parse(_ line: String, socket: String, processes: [ProcessEntry], tracked: [String: AgentKind]) -> Pane? {
        let socket = canonicalSocket(socket)
        guard let p = fields(line), let server = Int(p[0]), let pid = Int(p[4]) else { return nil }
        let prefix = "\(socket)|\(server)|\(p[3])|"
        var key = prefix + String(pid)
        if pid == -1, p[9] == "1" {
            let previous = tracked.keys.filter { $0.hasPrefix(prefix) }
            if previous.count == 1 { key = previous[0] }
        }
        let commandKind = AgentKind.detect(p[5])
        // tmux exposes only the basename. For agy, inspect argv before deciding
        // whether antigravity is a conversation or an ACP/admin/background command.
        let detected = commandKind == .agy && processes.contains(where: { $0.pid == pid })
            ? ProcessEntry.agent(root: pid, entries: processes)
            : commandKind ?? ProcessEntry.agent(root: pid, entries: processes)
        let marked = AgentKind(rawValue: p[8])
        guard let kind = marked ?? detected ?? tracked[key] else { return nil }
        var pane = Pane(socket: socket, serverPID: server, session: p[1], window: p[2], paneID: p[3], pid: pid, command: p[5], directory: p[6], title: p[7], kind: kind, dead: p[9] == "1", exitCode: Int(p[10]))
        if pid == -1 { pane.lastKnownRootPID = Int(key.dropFirst(prefix.count)) }
        pane.agentRunning = kind == .agy ? detected == .agy : detected != nil || marked != nil
        if p.count >= 12 { pane.terminalTitle = p[11] }
        if p.count == 16 {
            pane.terminalWindowName = p[12]
            pane.terminalPaneIndex = Int(p[15])
            if let layout = TerminalWindowLayout.parse(p[13], zoomed: p[14] == "1"), layout.panes.contains(where: { $0.id == pane.paneID }) {
                pane.terminalLayout = layout
            }
        }
        return pane
    }
    private static func fields(_ line: String) -> [String]? {
        let fields = line.components(separatedBy: separator)
        guard [11, 12, 16].contains(fields.count), Int(fields[0]) != nil, Int(fields[4]) != nil,
              fields[3].hasPrefix("%") else { return nil }
        return fields
    }
    static func windowsBySession(_ lines: [String]) -> [String: [Int]] {
        var windows = [String: Set<Int>]()
        // Use every row, including plain shell panes. A window with multiple
        // panes contributes one dot; sparse tmux indexes must not invent windows.
        for line in lines {
            guard let values = fields(line), let index = Int(values[2]), index >= 0 else { continue }
            windows[values[1], default: []].insert(index)
        }
        return windows.mapValues { $0.sorted() }
    }
    public func scan(extraSockets: [String] = [], tracked: [String: AgentKind] = [:], onlySockets: [String]? = nil, captureOutput: Bool = true) -> ScanResult {
        var result = ScanResult(panes: [], errors: [], successfulSockets: [], socketCount: 0)
        guard FileManager.default.isExecutableFile(atPath: executable) else { result.errors = ["找不到 tmux。请安装：brew install tmux，或在设置中指定路径。"]; return result }
        var processes = [ProcessEntry]()
        var processesOK = false
        do {
            let ps = try Command.run("/bin/ps", ["-axo", "pid=,ppid=,command="])
            if ps.status == 0 {
                processes = ProcessEntry.parse(ps.stdout)
                processesOK = !processes.isEmpty
                if !processesOK { result.errors.append("进程树为空；保留上次 Agent 状态。") }
            } else { result.errors.append("进程树读取失败：\(ps.stderr)") }
        } catch { result.errors.append(error.localizedDescription) }
        let sockets = onlySockets?.map(Self.canonicalSocket) ?? Self.sockets(extra: extraSockets)
        result.socketCount = sockets.count
        for socket in sockets {
            do {
                let text = try call(["list-panes", "-a", "-F", Self.format], socket: socket)
                let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
                let windows = Self.windowsBySession(lines)
                if lines.isEmpty || lines.contains(where: { Self.fields($0) == nil }) {
                    result.errors.append("\(URL(fileURLWithPath: socket).lastPathComponent)：tmux 返回了无法解析的 pane 数据；保留上次状态。")
                } else {
                    result.successfulSockets.insert(socket)
                }
                for line in lines {
                    guard var pane = Self.parse(line, socket: socket, processes: processes, tracked: tracked) else { continue }
                    pane.terminalWindowIndices = windows[pane.session]
                    // ps and tmux are separate snapshots. Missing process information
                    // is not evidence that a known agent has returned to its shell.
                    if tracked[pane.id] != nil, !pane.dead,
                       !processesOK || !processes.contains(where: { $0.pid == pane.pid }) {
                        result.successfulSockets.remove(socket)
                        continue
                    }
                    if !pane.dead, let agent = ProcessEntry.interactiveAgent(root: pane.pid, kind: pane.kind, entries: processes) {
                        pane.agentPID = agent.pid
                        pane.agentStartedAt = Self.processStart(agent.pid)
                    }
                    if captureOutput {
                        do { pane.output = try call(["capture-pane", "-p", "-J", "-t", pane.paneID, "-S", "-120"], socket: socket) }
                        catch { pane.captureOK = false; result.errors.append("\(pane.location)：\(error.localizedDescription)") }
                        pane.contextUsage = TerminalTelemetry.context(pane.output, kind: pane.kind)
                        pane.currentWork = TerminalTelemetry.work(pane.output, kind: pane.kind)
                        if !pane.dead { LocalSessionTelemetry.enrich(&pane, processes: processes) }
                    }
                    result.panes.append(pane)
                }
                if !processesOK { result.successfulSockets.remove(socket) }
            } catch {
                let message = error.localizedDescription
                if message.contains("no server running") || message.contains("No such file") || message.contains("Connection refused") { result.successfulSockets.insert(socket) }
                else { result.errors.append("\(URL(fileURLWithPath: socket).lastPathComponent)：\(message)") }
            }
        }
        // A deleted socket is authoritative evidence that that server is gone.
        for key in tracked.keys {
            if let socket = key.components(separatedBy: "|").first, !FileManager.default.fileExists(atPath: socket) { result.successfulSockets.insert(socket) }
        }
        return result
    }
    public func validate(_ pane: Pane, requireAgent: Bool = false) throws {
        let value = try call(["display-message", "-p", "-t", pane.paneID, "#{pid}|\(Self.rootPIDFormat)|#{pane_dead}|#{pane_current_command}"], socket: pane.socket).trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
        guard value.count == 4, value[0] == String(pane.serverPID), value[1] == String(pane.pid) else { throw DeckError.message("这个 pane 已被替换，请刷新后重试。") }
        if requireAgent {
            guard value[2] != "1", pane.agentRunning else { throw DeckError.message("Agent 已退出，未发送输入。") }
            if pane.kind != .custom, pane.kind == .agy || AgentKind.detect(value[3]) == nil {
                let ps = try Command.run("/bin/ps", ["-axo", "pid=,ppid=,command="])
                let detected = ProcessEntry.agent(root: pane.pid, entries: ProcessEntry.parse(ps.stdout))
                guard ps.status == 0, pane.kind == .agy ? detected == .agy : detected != nil else { throw DeckError.message("Agent 已退出或无法确认进程，未向 shell 发送输入。") }
            }
        }
    }
    public func send(_ text: String, to pane: Pane) throws {
        guard !text.isEmpty, !text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw DeckError.message("请发送单行文本；多行代码请在终端粘贴。") }
        try validate(pane, requireAgent: true)
        // Explicit paste boundaries keep prompt text out of typing shortcuts and
        // paste-burst heuristics. Use a private buffer without changing the clipboard.
        let buffer = "agentdeck-" + UUID().uuidString
        _ = try call(["load-buffer", "-b", buffer, "-"], socket: pane.socket, input: Data(text.utf8))
        defer { _ = try? call(["delete-buffer", "-b", buffer], socket: pane.socket) }
        try validate(pane, requireAgent: true)
        _ = try call(["paste-buffer", "-p", "-d", "-b", buffer, "-t", pane.paneID], socket: pane.socket)
        // Codex and other TUIs suppress submission briefly after rapid text input.
        // Submit as a separate key after that window, never as part of the paste.
        Thread.sleep(forTimeInterval: 0.25)
        try validate(pane, requireAgent: true)
        _ = try call(["send-keys", "-t", pane.paneID, "Enter"], socket: pane.socket)
    }
    public func interrupt(_ pane: Pane) throws {
        try validate(pane, requireAgent: true)
        _ = try call(["send-keys", "-t", pane.paneID, pane.kind == .agy ? "Escape" : "C-c"], socket: pane.socket)
    }
}
