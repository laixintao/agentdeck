import AppKit
import SwiftUI
import AgentDeckCore

struct SavedState: Codable {
    var seen: Set<String> = []
}

struct AgentLayoutSlot: Identifiable {
    let id: Int
    let record: AgentRecord?
}

@MainActor
final class DeckStore: NSObject, ObservableObject {
    @Published var records: [AgentRecord] = [] {
        didSet { stableLayout.update(records, at: lastRefresh ?? Date()) }
    }
    @Published var selection: String?
    @Published var errors: [String] = []
    @Published var lastRefresh: Date?
    @Published var refreshing = false
    @Published var actionBusy = false
    @Published var actionError: String?
    @Published var drafts: [String: String] = [:]
    @Published var socketCount = 0
    @Published var showSettings = false
    @Published var showDetail = false
    @Published var hermesSetupMessage: String?
    @AppStorage("tmuxPath") var tmuxPath = ""
    @AppStorage("extraSockets") var extraSockets = ""
    @AppStorage("hermesHome") var hermesHome = "~/.hermes"
    private var monitor = Monitor()
    private var stableLayout = StableAgentLayout()
    private var hermesGateway = HermesGateway()
    private var seen = Set<String>()
    private var loadedEvents = false
    private var latestEvents: [String: AgentEvent] = [:]
    private let persistence = EventStore()
    private var polling: Task<Void, Never>?
    private var scanGeneration = UUID()
    var runtimeSockets: [String] = []
    let demo: Bool
    var hasAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    var onReveal: (() -> Void)?

    init(demo: Bool = false) {
        self.demo = demo
        super.init()
        if demo { loadDemo(); return }
        let saved = persistence.load(SavedState.self, name: "state.json") ?? SavedState()
        seen = saved.seen
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resumeMonitoring), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resumeMonitoring), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshWhenActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        Task.detached(priority: .utility) { EventStore().prune() }
        startPolling()
    }
    private func startPolling() {
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
            }
        }
    }
    @objc private func resumeMonitoring(_ notification: Notification) {
        guard !demo else { return }
        // Sleep can strand an in-flight connection or timer. Start a new scan
        // generation immediately; late results from the previous one are ignored.
        polling?.cancel()
        scanGeneration = UUID()
        refreshing = false
        hermesGateway = HermesGateway()
        startPolling()
    }
    @objc private func refreshWhenActive(_ notification: Notification) {
        if Date().timeIntervalSince(lastRefresh ?? .distantPast) > 10 { resumeMonitoring(notification) }
    }
    var tmux: Tmux { Tmux(executable: tmuxPath.isEmpty ? nil : tmuxPath) }
    var helper: String {
        if hasAppBundle { return Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agentdeckctl").path }
        return URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("agentdeckctl").path
    }
    var live: [AgentRecord] { records.filter { $0.isVisible(at: lastRefresh ?? Date()) } }
    var selected: AgentRecord? { records.first { $0.id == selection } }
    var slots: [AgentLayoutSlot] {
        let current = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0) })
        return stableLayout.slots.enumerated().map { index, id in
            AgentLayoutSlot(id: index, record: id.flatMap { current[$0] })
        }
    }
    var visible: [AgentRecord] { slots.compactMap(\.record) }
    func refresh() async {
        #if DEBUG
        let verification = CommandLine.arguments.contains("--verify-runtime")
        if verification && runtimeSockets.isEmpty { return }
        #endif
        guard !demo, !refreshing else { return }
        refreshing = true
        let generation = scanGeneration
        defer { if generation == scanGeneration { refreshing = false } }
        let client = tmux, extras = extraSockets.components(separatedBy: .newlines).filter { !$0.isEmpty } + runtimeSockets
        let tracked = Dictionary(uniqueKeysWithValues: records.filter { $0.pane.hermesSession == nil }.map { ($0.id, $0.pane.kind) })
        let disk = persistence
        let excluded = loadedEvents ? seen : []
        let gateway = hermesGateway
        #if DEBUG
        let onlySockets = verification ? runtimeSockets : nil
        async let guiScan = verification ? nil : gateway.scan(home: hermesHome)
        #else
        let onlySockets: [String]? = nil
        async let guiScan: HermesGatewayScan? = gateway.scan(home: hermesHome)
        #endif
        let (scan, events) = await Task.detached(priority: .utility) {
            (client.scan(extraSockets: extras, tracked: tracked, onlySockets: onlySockets), disk.read(excluding: excluded))
        }.value
        guard generation == scanGeneration, !Task.isCancelled else { return }
        // Publish terminal results before awaiting the independent GUI connection.
        errors = scan.errors; socketCount = scan.socketCount
        ingest(scan, events: events)
        guard let gui = await guiScan else { return }
        guard generation == scanGeneration, !Task.isCancelled else { return }
        errors += gui.errors
        ingest(ScanResult(panes: gui.panes, errors: gui.errors, successfulSockets: gui.successfulSources, socketCount: 0), events: gui.events)
    }
    private func ingest(_ scan: ScanResult, events: [AgentEvent]) {
        for event in events where latestEvents[event.paneKey].map({ $0.date <= event.date }) ?? true { latestEvents[event.paneKey] = event }
        _ = monitor.ingest(scan, events: Array(latestEvents.values))
        lastRefresh = Date()
        records = Array(monitor.records.values)
        let incoming = events.filter { !seen.contains($0.id) }
        if !loadedEvents { seen.formIntersection(Set(events.map(\.id))); loadedEvents = true }
        seen.formUnion(incoming.map(\.id))
        if !incoming.isEmpty { persist() }
        if !visible.contains(where: { $0.id == selection }) {
            showDetail = false; selection = visible.first?.id
        }
    }
    func persist() {
        guard !demo else { return }
        do { try persistence.save(SavedState(seen: seen), name: "state.json") }
        catch { actionError = "无法保存会话状态：\(error.localizedDescription)" }
    }
    private(set) var floatingController: FloatingAgentsController?
    func startFloating() {
        guard floatingController == nil else { return }
        floatingController = FloatingAgentsController(store: self)
        floatingController?.start()
    }
    func openMain() {
        onReveal?()
        if let window = NSApp.windows.first(where: { $0.title == "AgentDeck" && $0.styleMask.contains(.titled) }) {
            window.deminiaturize(nil); window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func openAgent(_ id: String) {
        selection = id; showDetail = records.contains { $0.id == id }; openMain()
    }
    func perform(_ action: @escaping @Sendable () throws -> Void, then: (() -> Void)? = nil) {
        guard !demo, !actionBusy else { return }
        actionBusy = true
        Task {
            do { try await Task.detached(priority: .userInitiated) { try action() }.value; then?() }
            catch { actionError = error.localizedDescription }
            actionBusy = false
            await refresh()
        }
    }
    func send(_ text: String, to record: AgentRecord, onSuccess: (() -> Void)? = nil) {
        let sentAt = Date()
        if let ref = record.pane.hermesSession {
            performAsync { try await self.hermesGateway.send(text, to: ref); self.monitor.sentInput(record.id, now: sentAt); self.records = Array(self.monitor.records.values); onSuccess?() }
            return
        }
        let client = tmux, pane = record.pane
        perform({ try client.send(text, to: pane) }) { self.monitor.sentInput(pane.id, now: sentAt); self.records = Array(self.monitor.records.values); onSuccess?() }
    }
    func interrupt(_ record: AgentRecord) {
        if let ref = record.pane.hermesSession {
            performAsync { try await self.hermesGateway.interrupt(ref) }; return
        }
        let client = tmux, pane = record.pane
        perform { try client.interrupt(pane) }
    }
    func terminal(_ record: AgentRecord, revealErrors: Bool = false) {
        if let ref = record.pane.hermesSession {
            let client = tmux
            let sockets = Tmux.sockets(extra: extraSockets.components(separatedBy: .newlines) + runtimeSockets)
            performAsync {
                do {
                    // A previously discovered "local" row may belong to the CLI.
                    // Resolve its exact terminal breadcrumb before choosing a GUI.
                    let terminal = await Task.detached(priority: .userInitiated) {
                        Hermes.terminalPane(sessionID: ref.sessionID, home: URL(fileURLWithPath: ref.profileID), tmux: client, sockets: sockets)
                    }.value
                    if let terminal { try await TerminalNavigation.open(terminal, using: client); return }
                    if let app = NSWorkspace.shared.runningApplications.first(where: {
                        $0.bundleIdentifier == "com.nousresearch.hermes" || $0.localizedName == "Hermes"
                    }), app.activate(options: []) { return }
                    throw DeckError.message("未找到这个会话的运行中终端或 Hermes 桌面窗口。请确认会话仍在运行后刷新。")
                } catch { if revealErrors { self.openMain() }; throw error }
            }
            return
        }
        let pane = record.pane, client = tmux
        performAsync {
            do { try await TerminalNavigation.open(pane, using: client) }
            catch { if revealErrors { self.openMain() }; throw error }
        }
    }
    func copyAttach(_ record: AgentRecord) {
        if let ref = record.pane.hermesSession {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ref.sessionID, forType: .string); return
        }
        do {
            let command = try tmux.attachCommand(to: record.pane)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string)
        } catch { actionError = error.localizedDescription }
    }
    func exitAgent(_ record: AgentRecord) {
        if let ref = record.pane.hermesSession {
            performAsync { try await self.hermesGateway.close(ref); self.showDetail = false }
            return
        }
        let client = tmux, pane = record.pane
        perform({ try client.exitAgent(pane) }) { self.showDetail = false }
    }
    private func performAsync(_ action: @escaping @MainActor () async throws -> Void) {
        guard !demo, !actionBusy else { return }
        actionBusy = true
        Task {
            do { try await action() } catch { actionError = error.localizedDescription }
            actionBusy = false; await refresh()
        }
    }
    func installHermesHooks() {
        let home = (hermesHome as NSString).expandingTildeInPath, helper = helper
        let script = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/install-hermes-hooks.py").path
        let destination = persistence.root.appendingPathComponent("bin/agentdeckctl").path
        perform({
            guard let executable = Command.find("hermes") else { throw DeckError.message("找不到 Hermes，请先安装 Hermes。") }
            let python = try Hermes.installerPython(executable: executable)
            let result = try Command.run(python, [script, home, helper, destination], timeout: 15)
            guard result.status == 0 else { throw DeckError.message(result.stderr) }
        }) { self.hermesSetupMessage = "已接入。原配置已备份；下次启动 Hermes 时请批准这四个观察 hooks。" }
    }
    private func loadDemo() {
        let samples: [(AgentKind, String, String, AgentStatus, String)] = [
            (.codex, "支付服务重构", "payments-api", .working, "## 和 Shopee 的差异\n\n- 去掉了 `toc_domain` 列。\n- **鉴权逻辑**保持一致。\n- 支持 *按需加载* 和嵌套配置。\n\n```swift\nlet scope = \"payments\"\nauthorize(scope)\n```\n\n> 正在运行回归测试…"),
            (.claude, "修复登录重定向", "dashboard", .waiting, "Claude needs your permission\n\nDo you want to proceed?\n❯ 1. Yes\n  2. No"),
            (.hermes, "整理 API 文档", "developer-docs", .working, "**文档已更新**，新增鉴权示例。\n\n| 字段 | 类型 |\n| --- | --- |\n| `token` | string |\n| `expires` | number |\n\n1. 补充错误码说明\n2. 检查 [API 文档](https://example.com)\n\nYou ❯"),
            (.codex, "增加回归测试", "payments-api", .completed, "All 28 tests passed.\n\n› Ask Codex to do anything"),
            (.claude, "检查依赖升级", "web-client", .idle, "Dependency review ready.\n❯")
        ]
        records = samples.enumerated().map { index, value in
            var pane = Pane(socket: "/tmp/demo", serverPID: 1, session: "workspace", window: "\(index + 1)", paneID: "%\(index)", pid: index + 1, command: value.0.rawValue, directory: "/Projects/\(value.2)", title: value.1, kind: value.0, output: value.4)
            pane.contextUsage = ContextUsage(used: [48640, 132000, 28700, 102400, 38000][index], capacity: index == 0 || index == 3 ? 256000 : 200000, source: "演示数据")
            pane.currentWork = ["运行支付模块的回归测试", "需要批准修改 auth/callback.ts", "读取 API 定义，补充鉴权示例", "28 项测试全部通过", "等待下一项任务"][index]
            var record = AgentRecord(pane: pane, now: Date().addingTimeInterval(-Double(40 + index * 55)))
            record.status = value.3; record.reason = value.3 == .completed ? "Agent 已确认完成 · 精确事件" : "实时终端状态"
            return record
        }
        selection = nil
        socketCount = 1; lastRefresh = Date()
    }
}
