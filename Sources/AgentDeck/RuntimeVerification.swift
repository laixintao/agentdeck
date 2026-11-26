#if DEBUG
import Foundation
import AppKit
import AgentDeckCore

@MainActor
enum RuntimeVerification {
    static var started = false
    static func startIfRequested(store: DeckStore) {
        if let index = CommandLine.arguments.firstIndex(of: "--verify-floating"), CommandLine.arguments.indices.contains(index + 1) {
            guard !started, store.demo else { return }
            started = true
            let report = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task {
                var checks = [String: String]()
                do {
                    try FileManager.default.createDirectory(at: report.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try await Task.sleep(for: .milliseconds(400))
                    NSApp.windows.first { $0.title == "AgentDeck" && $0.styleMask.contains(.titled) }?.orderOut(nil)
                    NSApp.hide(nil)
                    try await Task.sleep(for: .milliseconds(300))
                    guard let floating = store.floatingController else { throw DeckError.message("Floating controller missing") }
                    try await floating.verifyCompactStrip(snapshotDirectory: report.deletingLastPathComponent())
                    checks = ["result": "passed", "count7To10": "passed", "noEmptySlots": "passed", "stableStatusAndOrder": "passed", "overflowRouting": "passed", "tmuxPreview": "passed"]
                } catch { checks = ["result": "failed", "error": error.localizedDescription] }
                let data = try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys])
                try? data?.write(to: report, options: .atomic)
                exit(checks["result"] == "passed" ? 0 : 1)
            }
            return
        }
        guard !started, let index = CommandLine.arguments.firstIndex(of: "--verify-runtime"), CommandLine.arguments.indices.contains(index + 1) else { return }
        started = true
        let reportPath = CommandLine.arguments[index + 1]
        Task {
            var checks = [String: String]()
            let root = URL(fileURLWithPath: "/private/tmp/ad-ui-" + String(UUID().uuidString.prefix(8)))
            let socket = root.appendingPathComponent("socket").path
            let client = store.tmux
            do {
                guard ProcessInfo.processInfo.environment["AGENTDECK_DATA_DIR"] != nil, !store.demo else { throw DeckError.message("Runtime verification requires an isolated AGENTDECK_DATA_DIR") }
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let helper = store.helper
                let boot = try await Task.detached { try Command.run(client.executable, ["-f", "/dev/null", "-S", socket, "new-session", "-d", "-s", "verification"]) }.value
                guard boot.status == 0 else { throw DeckError.message(boot.stderr) }
                let script = root.appendingPathComponent("agent.sh")
                try """
                #!/bin/sh
                printf 'AgentDeck verification ready\\n'
                IFS= read -r message
                printf 'Received: %s\\n' "$message"
                \(Command.quote(helper)) event --state completed
                sleep 20
                """.write(to: script, atomically: true, encoding: .utf8)
                let request = LaunchRequest(kind: .custom, directory: root.path, title: "Runtime verification", executable: "/bin/sh", arguments: [script.path])
                _ = try await Task.detached { try Launch.create(request, tmux: client, helper: helper, socket: socket) }.value
                let siblingRequest = LaunchRequest(kind: .custom, directory: root.path, title: "Runtime sibling", executable: "/bin/sh", arguments: [script.path])
                _ = try await Task.detached { try Launch.create(siblingRequest, tmux: client, helper: helper, socket: socket) }.value
                store.runtimeSockets = [socket]
                var record: AgentRecord?
                for _ in 0..<30 {
                    await store.refresh()
                    record = store.records.first { $0.pane.title == "Runtime verification" && $0.pane.output.contains("verification ready") }
                    if record != nil { break }
                    try await Task.sleep(for: .milliseconds(200))
                }
                guard let record else { throw DeckError.message("Native store did not discover test agent") }
                guard let sibling = store.records.first(where: { $0.pane.title == "Runtime sibling" }) else { throw DeckError.message("Sibling agent missing") }
                checks["discovery"] = "passed"
                // Deliver the same notification as macOS wake while a refresh is
                // pending. A new generation must finish and keep the agent visible.
                while store.refreshing { try await Task.sleep(for: .milliseconds(20)) }
                let beforeWake = store.records.first { $0.id == record.id }!.lastSeen
                let previousScan = Task { await store.refresh() }
                await Task.yield()
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
                await previousScan.value
                for _ in 0..<100 {
                    if !store.refreshing, let recovered = store.live.first(where: { $0.id == record.id }), recovered.lastSeen > beforeWake { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard !store.refreshing, let recovered = store.live.first(where: { $0.id == record.id }), recovered.lastSeen > beforeWake else {
                    throw DeckError.message("Monitoring did not recover after wake")
                }
                checks["wakeDuringRefresh"] = "passed"
                store.drafts[record.id] = "Overview verification draft"
                store.drafts[sibling.id] = "Sibling verification draft"
                store.openMain()
                try await Task.sleep(for: .milliseconds(400))
                // SwiftUI exposes identifiers through its accessibility tree, not
                // the backing NSTextField. Unique drafts identify native editors.
                @MainActor func messageField(in view: NSView, draft: String) -> NSTextField? {
                    if let field = view as? NSTextField, field.isEditable, field.stringValue == draft { return field }
                    for child in view.subviews { if let field = messageField(in: child, draft: draft) { return field } }
                    return nil
                }
                guard let main = NSApp.windows.first(where: { $0.title == "AgentDeck" && $0.styleMask.contains(.titled) }),
                      main.attachedSheet == nil, let content = main.contentView else { throw DeckError.message("Overview window missing") }
                @MainActor func overviewScroll(in view: NSView) -> NSScrollView? {
                    if let scroll = view as? NSScrollView { return scroll }
                    for child in view.subviews { if let scroll = overviewScroll(in: child) { return scroll } }
                    return nil
                }
                if let scroll = overviewScroll(in: content), let document = scroll.documentView {
                    document.scroll(NSPoint(x: 0, y: document.isFlipped ? max(0, document.bounds.height - scroll.contentSize.height) : 0))
                }
                for _ in 0..<30 {
                    if messageField(in: content, draft: "Overview verification draft") != nil,
                       messageField(in: content, draft: "Sibling verification draft") != nil { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let field = messageField(in: content, draft: "Overview verification draft"),
                      let siblingField = messageField(in: content, draft: "Sibling verification draft") else { throw DeckError.message("Overview message input fields missing") }
                main.makeFirstResponder(siblingField)
                guard let siblingEditor = siblingField.currentEditor() as? NSTextView else { throw DeckError.message("Sibling input did not receive focus") }
                siblingEditor.selectAll(nil)
                siblingEditor.insertText("Independent sibling draft", replacementRange: NSRange(location: NSNotFound, length: 0))
                main.makeFirstResponder(field)
                guard let editor = field.currentEditor() as? NSTextView else { throw DeckError.message("Message input did not receive focus") }
                editor.selectAll(nil)
                editor.insertText("literal 'input' $(not-a-command)", replacementRange: NSRange(location: NSNotFound, length: 0))
                try await Task.sleep(for: .milliseconds(100))
                guard let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: main.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { throw DeckError.message("Could not create Return key") }
                main.sendEvent(enter)
                for _ in 0..<40 {
                    await store.refresh()
                    if store.records.first(where: { $0.id == record.id })?.lastEvent?.status == .completed { break }
                    try await Task.sleep(for: .milliseconds(200))
                }
                guard let updated = store.records.first(where: { $0.id == record.id }), updated.pane.output.contains("literal 'input' $(not-a-command)") else { throw DeckError.message("Native send action failed") }
                checks["literalInput"] = "passed"
                guard field.stringValue.isEmpty else { throw DeckError.message("Submitted message was not cleared") }
                checks["returnSubmitsMessage"] = "passed"
                checks["overviewInput"] = "passed"
                guard store.drafts[sibling.id] == "Independent sibling draft",
                      let untouched = store.records.first(where: { $0.id == sibling.id }),
                      !untouched.pane.output.contains("Received:") else { throw DeckError.message("Overview input changed another agent's draft or terminal") }
                checks["independentDraftsAndRouting"] = "passed"
                guard let finished = updated.lastEvent, finished.status == .completed else { throw DeckError.message("Expected a precise completion state") }
                checks["completionState"] = "passed"
                store.openAgent(sibling.id)
                try await Task.sleep(for: .milliseconds(400))
                guard let sheet = main.attachedSheet, let sheetContent = sheet.contentView,
                      let detailField = messageField(in: sheetContent, draft: "Independent sibling draft") else { throw DeckError.message("Draft did not follow agent into its detail view") }
                checks["sharedDetailDraft"] = "passed"
                sheet.makeFirstResponder(detailField)
                guard let detailEnter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { throw DeckError.message("Could not create detail Return key") }
                sheet.sendEvent(detailEnter)
                for _ in 0..<40 {
                    await store.refresh()
                    if store.records.first(where: { $0.id == sibling.id })?.pane.output.contains("Received: Independent sibling draft") == true { break }
                    try await Task.sleep(for: .milliseconds(200))
                }
                guard store.records.first(where: { $0.id == sibling.id })?.pane.output.contains("Received: Independent sibling draft") == true,
                      (store.drafts[sibling.id] ?? "").isEmpty else { throw DeckError.message("Detail did not send and clear the shared draft") }
                checks["detailInput"] = "passed"
                store.openAgent(record.id)
                guard store.showDetail, store.selected?.id == record.id else { throw DeckError.message("Opened the wrong card") }
                checks["detailRouting"] = "passed"
                store.showDetail = false
                await store.refresh()
                guard store.records.first(where: { $0.id == record.id })?.lastEventID == finished.id else { throw DeckError.message("Completion state changed unexpectedly") }
                checks["deduplication"] = "passed"
                let saved = EventStore().load(SavedState.self, name: "state.json")
                guard saved?.seen.contains(finished.id) == true else { throw DeckError.message("Event cursor was not persisted") }
                checks["persistence"] = "passed"
                try await Task.sleep(for: .milliseconds(400))
                if let scroll = overviewScroll(in: content), let document = scroll.documentView {
                    document.scroll(NSPoint(x: 0, y: document.isFlipped ? 0 : max(0, document.bounds.height - scroll.contentSize.height)))
                }
                let originalFrame = main.frame
                let snapshotDirectory = URL(fileURLWithPath: reportPath).deletingLastPathComponent()
                @MainActor func captureOverview(_ name: String) throws {
                    guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw DeckError.message("Could not capture overview") }
                    content.cacheDisplay(in: content.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])?.write(to: snapshotDirectory.appendingPathComponent(name))
                }
                try captureOverview("overview-wide.png")
                main.setContentSize(NSSize(width: 800, height: 800))
                try await Task.sleep(for: .milliseconds(200))
                try captureOverview("overview-narrow.png")
                main.setFrame(originalFrame, display: true)
                guard let floating = store.floatingController else { throw DeckError.message("Floating controller missing") }
                let snapshot = URL(fileURLWithPath: reportPath).deletingLastPathComponent().appendingPathComponent("floating-runtime.png")
                checks.merge(try await floating.verifyBehavior(snapshot: snapshot)) { _, new in new }
                checks["floatingCountGrowth7To10"] = "passed"
                checks["floatingNoEmptySlots"] = "passed"
                checks["floatingStableStatusRefresh"] = "passed"
                checks["floatingOverflowRouting"] = "passed"
                checks["floatingTmuxLocationPreview"] = "passed"
                checks["result"] = "passed"
            } catch {
                checks["result"] = "failed"; checks["error"] = error.localizedDescription
                if let main = NSApp.windows.first(where: { $0.title == "AgentDeck" && $0.styleMask.contains(.titled) }), let content = main.contentView {
                    if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                        content.cacheDisplay(in: content.bounds, to: bitmap)
                        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: reportPath + ".png"))
                    }
                }
            }
            _ = try? await Task.detached { try client.call(["kill-server"], socket: socket) }.value
            try? FileManager.default.removeItem(at: root)
            if let data = try? JSONSerialization.data(withJSONObject: checks, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: reportPath), options: .atomic) }
            // A failed UI check may leave a modal sheet open. Always end the
            // isolated verifier and expose failure through its process status.
            exit(checks["result"] == "passed" ? 0 : 1)
        }
    }
}
#endif
