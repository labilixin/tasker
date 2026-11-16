import AppKit
import SwiftUI
import TaskerCore

struct PriorityPage: View {
    @ObservedObject var model: TaskerModel
    @ViewState private var editing: UUID?
    @ViewState private var name = ""
    @ViewState private var color = Color(nsColor: .controlAccentColor)
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "管理优先级", draggable: true) {
                Button(action: model.showList) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                }
                .panelButton(shape: .circle)
                .accessibilityLabel("返回任务列表")
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("优先级名称", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit { if validName { save() } }
                    ColorPicker("优先级颜色", selection: $color, supportsOpacity: false)
                        .labelsHidden()
                        .help("选择优先级颜色")
                    if editing != nil {
                        Button("取消", action: clearEdit).panelButton()
                    }
                    Button(editing == nil ? "新建优先级" : "保存", action: save)
                        .panelButton(prominent: true)
                        .disabled(!validName)
                }
                if let error = model.errorMessage { PanelError(message: error) }
                Text("上方优先级更高")
                    .font(.system(size: 12))
                    .foregroundStyle(PanelStyle.muted)
                if model.priorities.isEmpty {
                    Text("暂无优先级")
                        .foregroundStyle(PanelStyle.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(model.priorities.enumerated()), id: \.element.id) { index, priority in
                                row(priority, at: index)
                            }
                        }
                    }
                }
            }
            .padding(25)
        }
    }

    private var validName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else {
            model.errorMessage = TaskerError.invalidPriorityColor.localizedDescription
            return
        }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
            Int((min(max($0, 0), 1) * 255).rounded())
        }
        let hex = components.map { String(format: "%02X", $0) }.joined()
        if model.savePriority(id: editing, name: name, colorHex: hex) { clearEdit() }
    }

    private func clearEdit() {
        editing = nil
        name = ""
        color = Color(nsColor: .controlAccentColor)
        model.errorMessage = nil
    }

    private func row(_ priority: TaskPriority, at index: Int) -> some View {
        HStack(spacing: 9) {
            Circle().fill(PanelStyle.priorityColor(priority.colorHex)).frame(width: 9, height: 9)
            Text(priority.name).lineLimit(1)
            Spacer()
            moveButton(priority, up: true).disabled(index == 0)
            moveButton(priority, up: false).disabled(index == model.priorities.count - 1)
            Button("编辑") {
                editing = priority.id
                name = priority.name
                color = PanelStyle.priorityColor(priority.colorHex)
                model.errorMessage = nil
                nameFocused = true
            }
            .panelButton()
            .accessibilityLabel("编辑\(priority.name)")
            Button(role: .destructive) {
                model.deletePriority(priority) {
                    if editing == priority.id { clearEdit() }
                }
            } label: {
                Image(systemName: "trash").foregroundStyle(PanelStyle.red)
            }
            .panelButton()
            .accessibilityLabel("删除\(priority.name)")
        }
        .padding(.horizontal, 13)
        .frame(height: 51)
        .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func moveButton(_ priority: TaskPriority, up: Bool) -> some View {
        let label = up ? "上移" : "下移"
        return Button { model.movePriority(priority.id, up: up) } label: {
            Image(systemName: up ? "arrow.up" : "arrow.down")
        }
        .panelButton(shape: .circle)
        .accessibilityLabel(label + priority.name)
        .help(label)
    }
}

@ViewBuilder
func taskPriorityOptions(_ priorities: [TaskPriority]) -> some View {
    Text("未设置").tag(nil as UUID?)
    ForEach(priorities) { priority in
        Label {
            Text(priority.name)
        } icon: {
            Image(systemName: "flag.fill").foregroundStyle(PanelStyle.priorityColor(priority.colorHex))
        }
        .tag(Optional(priority.id))
    }
}
