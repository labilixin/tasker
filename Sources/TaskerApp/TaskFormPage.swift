import SwiftUI
import TaskerCore

struct TaskFormPage: View {
    @ObservedObject var model: TaskerModel
    @Binding var draft: TaskDetails
    let taskID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: taskID == nil ? "新建任务" : "任务详情", draggable: true) {
                if taskID == nil {
                    PanelPinButton(model: model)
                }
                let closeLabel = taskID == nil ? "返回上一级" : "关闭表单"
                Button(action: taskID == nil ? model.returnFromCreate : model.cancelTaskForm) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                }
                .panelButton(shape: .circle)
                .accessibilityLabel(closeLabel)
                .help(closeLabel)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        fieldLabel("任务标题")
                        TitleInput(text: $draft.title, focusRequest: model.focusRequest, submit: model.saveTask)
                            .frame(height: 38)
                    }
                    dateField("截止", value: $draft.dueAt, canClear: true)
                    if let taskID, let task = model.tasks.first(where: { $0.id == taskID }) {
                        dateField("创建", value: $model.editedCreatedAt, saved: task.createdAt)
                        if task.progress == 100 {
                            dateField("完成", value: $model.editedCompletedAt, saved: task.completedAt)
                        }
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            fieldLabel("分类", optional: true)
                            Picker("分类", selection: $draft.categoryID) {
                                Text("未分类").tag(nil as UUID?)
                                ForEach(model.categories) { category in
                                    Label {
                                        Text(category.name)
                                    } icon: {
                                        Image(systemName: "circle.fill")
                                            .foregroundStyle(PanelStyle.categoryColor(category.colorKey))
                                    }
                                    .tag(Optional(category.id))
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .formField()
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            fieldLabel("优先级", optional: true)
                            Picker("优先级", selection: $draft.priorityID) {
                                taskPriorityOptions(model.priorities)
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .formField()
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        fieldLabel("备注", optional: true)
                        TextEditor(text: $draft.notes)
                            .font(.system(size: 14))
                            .scrollContentBackground(.hidden)
                            .padding(5)
                            .frame(minHeight: 90)
                            .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("备注")
                    }
                }
                .padding(.horizontal, 25)
                .padding(.vertical, 23)
            }
            if let error = model.errorMessage { PanelError(message: error).padding(.horizontal, 25).padding(.bottom, 10) }
            Divider()
            HStack(spacing: 9) {
                if let taskID {
                    Button("删除任务", role: .destructive) { model.deleteTask(taskID) }
                        .buttonStyle(.plain)
                        .foregroundStyle(PanelStyle.red)
                }
                Spacer()
                Button("取消", action: model.cancelTaskForm)
                    .panelButton()
                Button(action: model.saveTask) {
                    HStack(spacing: 8) {
                        Text(taskID == nil ? "保存任务" : "保存修改")
                        Image(systemName: "return")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .panelButton(prominent: true)
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 25)
            .frame(height: 68)
        }
    }

    private func dateField(_ label: String, value: Binding<Date?>, saved: Date? = nil,
                           canClear: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                fieldLabel("\(label)时间", optional: canClear)
                Spacer()
                if canClear, value.wrappedValue != nil {
                    Button("清除") { value.wrappedValue = nil }
                        .buttonStyle(.link)
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityLabel("清除\(label)时间")
                }
            }
            if let date = value.wrappedValue ?? saved {
                let selection = Binding(
                    get: { value.wrappedValue ?? date },
                    set: { value.wrappedValue = $0 }
                )
                HStack(spacing: 12) {
                    DatePicker("\(label)日期", selection: selection, displayedComponents: .date)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .formField()
                    DatePicker("\(label)时间", selection: selection, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .formField()
                }
            } else {
                Button {
                    let now = Date.now
                    value.wrappedValue = Calendar.autoupdatingCurrent.dateInterval(of: .minute, for: now)?.start ?? now
                } label: { Label("设置\(label)时间", systemImage: "calendar") }
                    .panelButton()
            }
        }
    }

    private func fieldLabel(_ label: String, optional: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .semibold))
            if optional { Text("可选").font(.system(size: 11)).foregroundStyle(PanelStyle.muted) }
        }
    }
}

private extension View {
    func formField() -> some View {
        self.padding(.horizontal, 10)
            .frame(height: 39)
            .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}
