import AppKit
import SwiftUI
import TaskerCore

// Command Line Tools ships the State property wrapper without the SwiftUI macro plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

enum PanelStyle {
    static let surface = Color(nsColor: .controlBackgroundColor).opacity(0.62)
    static let line = Color(nsColor: .separatorColor)
    static let ink = Color.primary
    static let muted = Color.secondary
    static let accent = Color.accentColor
    static let green = Color(nsColor: .systemGreen)
    static let red = Color(nsColor: .systemRed)

    static func priorityColor(_ hex: String) -> Color {
        guard let rgb = UInt32(hex, radix: 16) else { return accent }
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    static func categoryColor(_ key: String) -> Color {
        switch key {
        case "teal": return Color(nsColor: .systemTeal)
        case "amber": return Color(nsColor: .systemOrange)
        case "pink": return Color(nsColor: .systemPink)
        case "blue": return Color(nsColor: .systemBlue)
        case "purple": return Color(nsColor: .systemPurple)
        default: return Color(nsColor: .systemIndigo)
        }
    }
}

struct TaskerPanel: View {
    @ObservedObject var model: TaskerModel

    var body: some View {
        let cornerRadius: CGFloat = 28
        Group {
            switch model.page {
            case .list:
                TaskListPage(model: model)
            case .create:
                TaskFormPage(model: model, draft: $model.createDraft, taskID: nil)
            case let .details(id):
                TaskFormPage(model: model, draft: $model.editDraft, taskID: id)
            case .categories:
                CategoryPage(model: model)
            case .priorities:
                PriorityPage(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassSurface(cornerRadius: cornerRadius)
        .overlay(alignment: .topTrailing) {
            if model.showMoreMenu { moreMenu.padding(.top, 64).padding(.trailing, 25) }
        }
        .overlay {
            if let confirmation = model.confirmation { confirmationOverlay(confirmation) }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    private var moreMenu: some View {
        VStack(alignment: .leading, spacing: 4) {
            menuButton("快速创建", icon: "plus", shortcut: model.createShortcutError == nil ? TaskerShortcut.create.label : nil) {
                model.startCreate()
            }
            .disabled(!model.isReady)
            if let status = model.listShortcutError {
                menuButton("隐藏菜单栏图标", icon: "checkmark.square") {}
                    .disabled(true)
                Text("列表快捷键不可用（\(status)）")
                    .font(.caption)
                    .foregroundStyle(PanelStyle.muted)
                    .padding(.horizontal, 8)
            } else {
                menuButton(model.isIconVisible ? "隐藏菜单栏图标" : "显示菜单栏图标", icon: "checkmark.square") {
                    model.toggleIcon()
                }
            }
            if let status = model.createShortcutError {
                Text("快速创建快捷键不可用（\(status)）")
                    .font(.caption)
                    .foregroundStyle(PanelStyle.muted)
                    .padding(.horizontal, 8)
            }
            Divider().padding(.vertical, 2)
            menuButton("退出 Tasker", icon: "rectangle.portrait.and.arrow.right", shortcut: "⌘Q") { model.onQuit?() }
        }
        .padding(7)
        .frame(width: 236)
        .glassSurface(cornerRadius: 16)
        .shadow(color: .black.opacity(0.20), radius: 14, y: 8)
    }

    private func menuButton(_ title: String, icon: String, shortcut: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
                Spacer(minLength: 4)
                if let shortcut { Text(shortcut).foregroundStyle(PanelStyle.muted) }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 29)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    private func confirmationOverlay(_ confirmation: TaskerModel.Confirmation) -> some View {
        ZStack {
            Color.black.opacity(0.24)
            VStack(alignment: .leading, spacing: 13) {
                Text(confirmation.title).font(.headline)
                Text(confirmation.message).foregroundStyle(PanelStyle.muted)
                HStack {
                    Spacer()
                    Button("取消") { model.confirmation = nil }
                        .panelButton()
                    Button("删除", role: .destructive) {
                        model.confirmation = nil
                        confirmation.delete()
                    }
                    .panelButton(prominent: true)
                    .tint(PanelStyle.red)
                }
                .padding(.top, 6)
            }
            .padding(20)
            .frame(maxWidth: 325)
            .glassSurface(cornerRadius: 18)
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        }
        .accessibilityAddTraits(.isModal)
    }
}

struct PanelHeader<Trailing: View>: View {
    let title: String
    var draggable = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 11) {
            HStack {
                Text(title).font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if draggable { WindowDragRegion().accessibilityHidden(true) }
            }
            trailing
        }
        .padding(.horizontal, 25)
        .frame(height: 78)
    }
}

struct PanelWindowButtons: View {
    @ObservedObject var model: TaskerModel

    var body: some View {
        let pinned = model.isPanelPinned
        let pinLabel = pinned ? "取消置顶" : "置顶"
        HStack(spacing: 9) {
            Button(action: model.togglePanelPin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
            }
            .panelButton(prominent: pinned, shape: .circle)
            .accessibilityLabel(pinLabel)
            .help(pinLabel)
            Button { model.onClosePanel?() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
            }
            .panelButton(shape: .circle)
            .accessibilityLabel("关闭窗口")
            .help("关闭窗口")
        }
    }
}

private struct WindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

extension View {
    func panelButton(prominent: Bool = false, shape: ButtonBorderShape = .automatic) -> some View {
        self.panelButtonStyle(prominent: prominent)
            .controlSize(.large)
            .buttonBorderShape(shape)
    }

    @ViewBuilder
    private func panelButtonStyle(prominent: Bool) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) }
            else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) }
            else { self.buttonStyle(.bordered) }
        }
    }

    @ViewBuilder
    func glassSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(PanelStyle.line).allowsHitTesting(false) }
        }
    }
}

struct PanelError: View {
    var message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.system(size: 12))
            .foregroundStyle(PanelStyle.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MenuRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? PanelStyle.ink : PanelStyle.muted.opacity(0.65))
            .background(
                isEnabled && (hovering || configuration.isPressed) ? PanelStyle.accent.opacity(0.16) : .clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
            .onHover { hovering = $0 }
    }
}
