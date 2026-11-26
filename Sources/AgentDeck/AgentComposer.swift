import SwiftUI
import AgentDeckCore

struct AgentComposer: View {
    @ObservedObject var store: DeckStore
    let record: AgentRecord
    @State private var confirmInterrupt = false

    private var input: Binding<String> {
        Binding(get: { store.drafts[record.id] ?? "" }, set: { store.drafts[record.id] = $0 })
    }
    private var canControl: Bool { record.isPresent && !record.pane.dead && !store.demo }
    private var canSend: Bool { canControl && record.status != .waiting && !store.actionBusy }
    private var hasMessage: Bool { !input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            Button { confirmInterrupt = true } label: {
                Image(systemName: "stop.fill").font(.system(size: 12)).frame(width: 24, height: 32)
            }.buttonStyle(.plain).foregroundStyle(DeckTheme.muted)
                .help("中断任务").accessibilityLabel("中断任务")
                .disabled(!canControl || store.actionBusy)
            TextField(record.status == .waiting ? "在原应用中确认" : "发送消息…", text: input)
                .textFieldStyle(.plain).font(.system(size: 14)).onSubmit(send)
                .accessibilityLabel("发送消息")
                .accessibilityIdentifier("message-input-\(record.id)")
                .disabled(!canControl || record.status == .waiting)
            if record.status == .waiting {
                Button { store.terminal(record) } label: {
                    Image(systemName: "arrow.up.forward.app").frame(width: 32, height: 32)
                }.buttonStyle(.plain).foregroundStyle(DeckTheme.accent)
                    .help("打开原应用确认").accessibilityLabel("打开原应用确认")
                    .disabled(!canControl || store.actionBusy)
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DeckTheme.background).frame(width: 32, height: 32)
                        .background(DeckTheme.accent.opacity(canSend && hasMessage ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).disabled(!canSend || !hasMessage)
                    .help("发送消息（Return）").accessibilityLabel("发送消息")
            }
        }.padding(8).background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            .confirmationDialog("中断当前任务？", isPresented: $confirmInterrupt) {
                Button("中断任务", role: .destructive) { store.interrupt(record) }
            }
    }

    private func send() {
        guard canSend, hasMessage else { return }
        let message = input.wrappedValue
        store.send(message, to: record) {
            if store.drafts[record.id] == message { store.drafts[record.id] = nil }
        }
    }
}
