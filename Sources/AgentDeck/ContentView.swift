import SwiftUI
import AppKit
import AgentDeckCore

struct ContentView: View {
    @ObservedObject var store: DeckStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        agents
        .background(DeckTheme.background).foregroundStyle(DeckTheme.text)
        .tint(DeckTheme.accent).preferredColorScheme(.dark)
        .frame(minWidth: 800, minHeight: 540)
        .onAppear { store.onReveal = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) } }
        .sheet(isPresented: $store.showSettings) { SettingsView(store: store) }
        .sheet(isPresented: $store.showDetail) {
            if let record = store.selected {
                InspectorView(store: store, record: record).id(record.id)
                    .frame(width: 760, height: 700).preferredColorScheme(.dark)
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { store.actionError != nil }, set: { if !$0 { store.actionError = nil } })) {
            Button("好", role: .cancel) { store.actionError = nil }
        } message: { Text(store.actionError ?? "") }
    }
    private var agents: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.visible.isEmpty {
                VStack(spacing: 18) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 32, weight: .light)).foregroundStyle(DeckTheme.muted)
                    Text("暂无 Agent").font(.system(size: 17, weight: .medium))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let slots = store.slots
                    let columnCount = min(4, max(2, Int(geometry.size.width / 280)))
                    let rowCount = max(1, (slots.count + columnCount - 1) / columnCount)
                    let paneHeight = max(320, geometry.size.height / CGFloat(rowCount))
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: columnCount), alignment: .leading, spacing: 0) {
                            ForEach(slots) { slot in
                                if let record = slot.record {
                                    AgentCard(store: store, record: record, height: paneHeight) { store.selection = record.id; store.showDetail = true }.id(record.id)
                                        .contextMenu {
                                            Button(record.pane.hermesSession == nil ? "打开 tmux" : "打开 Hermes") { store.terminal(record) }
                                                .disabled(store.demo || store.actionBusy)
                                        }
                                } else {
                                    Color.clear.frame(height: paneHeight).accessibilityHidden(true)
                                }
                            }
                        }
                    }.scrollIndicators(.never)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct AgentCard: View {
    @ObservedObject var store: DeckStore
    let record: AgentRecord
    var height: CGFloat = 480
    var onOpen: () -> Void
    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: record.completionHighlight(at: Date()) == 0)) { timeline in
            content(completionEmphasis: record.completionHighlight(at: timeline.date))
        }
    }
    private func content(completionEmphasis: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: onOpen) {
                    HStack(spacing: 12) {
                        AnimatedAgentIcon(kind: record.pane.kind, status: record.status, size: 36, completionEmphasis: completionEmphasis)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.pane.title.isEmpty ? record.pane.project : record.pane.title)
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(record.pane.hermesSession == nil ? 1 : 2)
                            if record.pane.hermesSession == nil {
                                Text("tmux · \(record.pane.session)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(DeckTheme.muted)
                                    .lineLimit(1).truncationMode(.middle)
                                    .help("tmux session: \(record.pane.session)")
                            }
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(record.status.title + " · 查看详情")
                    .accessibilityLabel("\(record.pane.kind.title)，\(record.status.title)" + (record.pane.hermesSession == nil ? "，tmux session \(record.pane.session)" : "") + "，查看详情")
                Button { store.terminal(record) } label: {
                    Image(systemName: "arrow.up.forward.app").font(.system(size: 14))
                        .frame(width: 30, height: 30)
                        .background(DeckTheme.panel)
                }.buttonStyle(.plain).foregroundStyle(DeckTheme.muted)
                    .help(record.pane.hermesSession == nil ? "跳转到对应 tmux pane" : "打开 Hermes")
                    .accessibilityLabel(record.pane.hermesSession == nil ? "打开 tmux" : "打开 Hermes")
                    .disabled(!record.isPresent || store.demo || store.actionBusy)
                if record.pane.hermesSession == nil {
                    TmuxPaneThumbnail(pane: record.pane).layoutPriority(1)
                }
                Spacer(minLength: 0)
            }.frame(height: 40).padding(.horizontal, 12).padding(.vertical, 8)
            AgentActivityStatus(status: record.status, completionEmphasis: completionEmphasis)
            LiveOutputPreview(output: record.pane.previewOutput ?? TerminalTelemetry.preview(record.pane.output, kind: record.pane.kind))
            ContextMeter(usage: record.pane.contextUsage)
                .padding(.horizontal, 12).padding(.vertical, 10)
            AgentComposer(store: store, record: record)
        }.frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
            .background(DeckTheme.surface.overlay(AgentStatus.completed.color.opacity(0.10 * completionEmphasis)))
            .overlay(alignment: .trailing) { Rectangle().fill(DeckTheme.line).frame(width: 1).allowsHitTesting(false) }
            .overlay(alignment: .bottom) { Rectangle().fill(DeckTheme.line).frame(height: 1).allowsHitTesting(false) }
    }
}

struct LiveOutputPreview: View {
    let output: String
    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                      MarkdownOutput(output: output.isEmpty ? "—" : output).equatable()
                        .foregroundStyle(DeckTheme.text.opacity(0.84))
                        .frame(minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
                        .padding(10)
                      Color.clear.frame(height: 1).id("latest-output")
                    }
                }.scrollIndicators(.never).defaultScrollAnchor(.bottom)
                    .onAppear { proxy.scrollTo("latest-output", anchor: .bottom) }
                    .onChange(of: output) { _, _ in proxy.scrollTo("latest-output", anchor: .bottom) }
            }
        }.frame(maxHeight: .infinity).background(Color.black.opacity(0.16))
    }
}

struct ContextMeter: View {
    let usage: ContextUsage?
    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text("Context").foregroundStyle(DeckTheme.muted)
                Spacer()
                Text(usage?.label ?? "—").monospacedDigit().foregroundStyle(usage == nil ? DeckTheme.muted : DeckTheme.text)
            }.font(.system(size: 12, weight: .medium))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(DeckTheme.line)
                    if let percent = usage?.percent {
                        Capsule().fill(percent >= 85 ? AgentStatus.waiting.color : DeckTheme.accent.opacity(0.75))
                            .frame(width: geometry.size.width * percent / 100)
                    }
                }
            }.frame(height: 4)
        }.help(usage.map { value in
            if let used = value.used, let capacity = value.capacity { return "\(used.formatted()) / \(capacity.formatted()) tokens · \(value.source)" }
            return value.source
        } ?? "当前会话尚未提供 context 用量")
    }
}
