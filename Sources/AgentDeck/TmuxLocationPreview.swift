import SwiftUI
import AgentDeckCore

struct TmuxLocationPreview: View {
    let pane: Pane

    private var window: String {
        if let name = pane.terminalWindowName, !name.isEmpty { return "\(pane.window): \(name)" }
        return pane.window
    }
    private var paneLabel: String {
        pane.terminalPaneIndex.map { "\($0) · \(pane.paneID)" } ?? pane.paneID
    }
    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let layout = pane.terminalLayout {
                    ZStack(alignment: .topTrailing) {
                        TmuxPaneMap(layout: layout, target: pane.paneID)
                        if layout.zoomed {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 7, weight: .semibold)).padding(3)
                                .background(DeckTheme.surface, in: RoundedRectangle(cornerRadius: 3))
                                .help("窗口已放大；示意图显示完整分屏布局")
                        }
                    }
                } else {
                    Image(systemName: "terminal").font(.system(size: 24)).foregroundStyle(DeckTheme.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(height: 60)
            Group {
                if let windows = pane.terminalWindowIndices, !windows.isEmpty {
                    TmuxWindowDots(windows: windows, selected: Int(pane.window), compactWidth: 124)
                } else { Color.clear }
            }.frame(height: 5)
            Text(pane.session)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(DeckTheme.text).lineLimit(1).truncationMode(.middle)
                .frame(height: 14)
        }.frame(width: 124, height: 92, alignment: .top)
            .help("Session \(pane.session) · Window \(window) · Pane \(paneLabel)")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session \(pane.session)，Window \(window)，Pane \(paneLabel)")
    }
}

private struct TmuxWindowDots: View {
    let windows: [Int]
    let selected: Int?
    var compactWidth: CGFloat? = nil

    var body: some View {
        let columns = compactWidth == nil ? min(12, windows.count) : windows.count
        let diameter = compactWidth.map { min(4, $0 / CGFloat(columns) * 0.6) } ?? 5
        let spacing = compactWidth.map { min(3, max(0, ($0 - CGFloat(columns) * diameter) / CGFloat(max(1, columns - 1)))) } ?? 4
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(diameter), spacing: spacing), count: columns), spacing: spacing) {
            ForEach(windows, id: \.self) { index in
                Circle().fill(index == selected ? DeckTheme.accent : Color.white.opacity(0.22))
                    .frame(width: diameter, height: diameter)
                    .accessibilityLabel("Window \(index)" + (index == selected ? "，当前 Agent 所在窗口" : ""))
            }
        }.frame(width: CGFloat(columns) * diameter + CGFloat(columns - 1) * spacing)
            .accessibilityElement(children: .combine)
    }
}

struct TmuxPaneThumbnail: View {
    let pane: Pane
    var width: CGFloat = 54
    var height: CGFloat = 30

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let layout = pane.terminalLayout {
                    TmuxPaneMap(layout: layout, target: pane.paneID, showsLabels: false, tint: pane.kind.color)
                } else {
                    Image(systemName: "terminal").font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.padding(2)
                .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                .frame(width: width, height: height)
            if let windows = pane.terminalWindowIndices, !windows.isEmpty {
                TmuxWindowDots(windows: windows, selected: Int(pane.window), compactWidth: width)
                    .frame(height: 5)
            }
        }.frame(width: width).fixedSize()
            .help("Session \(pane.session) · Window \(pane.window) · Pane \(pane.paneID)" + (pane.terminalLayout == nil ? " · 布局暂不可用" : ""))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("tmux 位置：\(pane.location)")
    }
}

private struct TmuxPaneMap: View {
    let layout: TerminalWindowLayout
    let target: String
    var showsLabels = true
    var tint = DeckTheme.accent
    var body: some View {
        GeometryReader { geometry in
            let x = geometry.size.width / CGFloat(layout.width)
            let y = geometry.size.height / CGFloat(layout.height)
            ZStack(alignment: .topLeading) {
                ForEach(layout.panes) { region in
                    let selected = region.id == target
                    let width = max(1, CGFloat(region.width) * x - 1)
                    let height = max(1, CGFloat(region.height) * y - 1)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(selected ? tint.opacity(0.30) : Color.white.opacity(0.04))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? tint : Color.white.opacity(0.18), lineWidth: selected ? 1.5 : 0.5))
                        .overlay {
                            if showsLabels && width >= 22 && height >= 14 {
                                Text(region.id).font(.system(size: 9, weight: selected ? .bold : .regular, design: .monospaced))
                                    .foregroundStyle(selected ? tint : DeckTheme.muted)
                            }
                        }
                        .frame(width: width, height: height)
                        .offset(x: CGFloat(region.x) * x, y: CGFloat(region.y) * y)
                }
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("tmux 分屏布局，共 \(layout.panes.count) 个 pane，目标 \(target)" + (layout.zoomed ? "，窗口已放大" : ""))
    }
}
