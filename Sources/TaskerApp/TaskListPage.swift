import SwiftUI
import TaskerCore

struct TaskListPage: View {
    @ObservedObject var model: TaskerModel
    @Environment(\.calendar) private var calendar
    @FocusState private var newButtonFocused: Bool
    @ViewState private var drop: DropPosition?

    private struct DropPosition: Equatable {
        let taskID: UUID
        let after: Bool
    }

    private static let rowHeight: CGFloat = 106
    private static let rowSpacing: CGFloat = 6
    private static let reorderSpace = "task-priority-list"

    var body: some View {
        let selectedDate = model.calendarDate ?? .now
        let tasks = model.visibleTasks(calendar: calendar, selectedDate: selectedDate)
        VStack(spacing: 0) {
            PanelHeader(title: "任务", draggable: true) {
                HStack(spacing: 9) {
                    Picker("浏览模式", selection: $model.browseMode) {
                        Text("列表").tag(TaskerModel.BrowseMode.list)
                        Text("日历").tag(TaskerModel.BrowseMode.calendar)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Button { model.startCreate() } label: {
                        Label("新建任务", systemImage: "plus").fixedSize(horizontal: true, vertical: false)
                    }
                    .panelButton(prominent: true)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!model.isReady)
                    .focused($newButtonFocused)
                    Button("生成报告", action: model.startReport)
                        .panelButton()
                        .fixedSize()
                        .disabled(!model.isReady)
                    Button { model.showMoreMenu.toggle() } label: {
                        Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                    }
                    .panelButton(shape: .circle)
                    .accessibilityLabel("更多")
                    PanelPinButton(model: model)
                    Button { model.onClosePanel?() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                    }
                    .panelButton(shape: .circle)
                    .accessibilityLabel("关闭窗口")
                    .help("关闭窗口")
                }
            }
            VStack(spacing: 0) {
                scopes
                HStack {
                    TaskSortBar(model: model)
                    Spacer(minLength: 5)
                    if model.browseMode == .list {
                        Toggle("显示已完成", isOn: Binding(get: { model.showCompleted }, set: model.setShowCompleted))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                }
                .foregroundStyle(PanelStyle.muted)
                .font(.system(size: 12, weight: .semibold))
                .frame(height: 52)
                if model.browseMode == .calendar {
                    TaskCalendarControls(
                        date: Binding(get: { selectedDate }, set: { model.calendarDate = $0 }),
                        filter: $model.calendarFilter
                    )
                    .padding(.bottom, 9)
                }
                if let error = model.errorMessage { PanelError(message: error).padding(.bottom, 9) }
                taskList(tasks)
                    .id(model.browseMode)
                    .id(model.calendarFilter)
                    .id(model.calendarDate)
                footer(taskCount: tasks.count)
            }
            .padding(.horizontal, 25)
        }
        .onChange(of: model.focusRequest, initial: true) { _, _ in
            if model.isReady { newButtonFocused = true }
        }
        .onChange(of: model.sortRules) { _, _ in drop = nil }
        .onChange(of: model.browseMode) { _, _ in drop = nil }
    }

    private var scopes: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        scopeButton("全部", .all).id(TaskScope.all.preferenceKey)
                        scopeButton("未分类", .uncategorized).id(TaskScope.uncategorized.preferenceKey)
                        ForEach(model.categories) { category in
                            let scope = TaskScope.category(category.id)
                            scopeButton(category.name, scope, color: PanelStyle.categoryColor(category.colorKey))
                                .id(scope.preferenceKey)
                        }
                    }
                    .padding(5)
                }
                .scrollIndicators(.never)
                .onChange(of: model.scope, initial: true) { _, scope in
                    proxy.scrollTo(scope.preferenceKey)
                }
            }
            .background(PanelStyle.surface, in: Capsule())
            Button { model.startCategories() } label: {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .semibold))
            }
            .panelButton(shape: .circle)
            .accessibilityLabel("管理分类")
            .help("管理分类")
            .disabled(!model.isReady)
            Button(action: model.startPriorities) {
                Image(systemName: "flag")
                    .font(.system(size: 13, weight: .semibold))
            }
            .panelButton(shape: .circle)
            .accessibilityLabel("管理优先级")
            .help("管理优先级")
            .disabled(!model.isReady)
        }
        .frame(height: 43)
    }

    private func scopeButton(_ name: String, _ scope: TaskScope, color: Color? = nil) -> some View {
        let selected = scope == model.scope
        return Button { model.select(scope) } label: {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(name).lineLimit(1)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? PanelStyle.ink : PanelStyle.muted)
            .padding(.horizontal, 12)
            .frame(minWidth: 66)
            .frame(height: 32)
            .background(selected ? PanelStyle.accent.opacity(0.17) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func taskList(_ tasks: [TaskRecord]) -> some View {
        Group {
            if !model.isReady {
                VStack(spacing: 10) {
                    Button("重新读取") { model.load() }.panelButton()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tasks.isEmpty {
                Text(emptyMessage)
                    .foregroundStyle(PanelStyle.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    ScrollView {
                        LazyVStack(spacing: Self.rowSpacing) {
                            ForEach(tasks) { task in
                                TaskRow(task: task, category: model.categories.first { $0.id == task.details.categoryID },
                                        now: timeline.date, model: model,
                                        dropAfter: drop?.taskID == task.id ? drop?.after : nil,
                                        reorder: reorderGesture(task: task, among: tasks))
                                    .frame(height: Self.rowHeight)
                            }
                        }
                        .coordinateSpace(name: Self.reorderSpace)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var emptyMessage: String {
        if model.browseMode == .list { return "暂无任务" }
        return model.calendarFilter == .completed ? "当日没有完成的任务" : "当日没有创建的任务"
    }

    private func reorderGesture(task: TaskRecord, among tasks: [TaskRecord]) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.reorderSpace))
            .onChanged { drag in
                drop = dropPosition(at: drag.location.y, source: task, among: tasks)
            }
            .onEnded { drag in
                if let destination = dropPosition(at: drag.location.y, source: task, among: tasks) {
                    _ = model.moveTask(task.id, relativeTo: destination.taskID, after: destination.after)
                }
                drop = nil
            }
    }

    private func dropPosition(at y: CGFloat, source: TaskRecord, among tasks: [TaskRecord]) -> DropPosition? {
        let stride = Self.rowHeight + Self.rowSpacing
        let index = Int(floor(y / stride))
        guard tasks.indices.contains(index) else { return nil }
        let target = tasks[index]
        guard target.id != source.id, model.sharesManualOrder(source, target) else { return nil }
        return DropPosition(taskID: target.id, after: y - CGFloat(index) * stride >= Self.rowHeight / 2)
    }

    private func footer(taskCount: Int) -> some View {
        HStack(spacing: 14) {
            if model.listShortcutError == nil {
                shortcutHint(.list, title: "任务列表")
            } else {
                Text("列表快捷键不可用")
            }
            if model.createShortcutError == nil {
                shortcutHint(.create, title: "快速创建")
            }
            Spacer()
            Text("\(taskCount) 项任务")
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("版本 \(version)")
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(PanelStyle.muted)
        .frame(height: 54)
    }

    private func shortcutHint(_ shortcut: TaskerShortcut, title: String) -> some View {
        HStack(spacing: 5) {
            Text(shortcut.label)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(PanelStyle.surface, in: Capsule())
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TaskRow<Reorder: Gesture>: View {
    let task: TaskRecord
    let category: TaskerCore.Category?
    let now: Date
    let model: TaskerModel
    let dropAfter: Bool?
    let reorder: Reorder
    @ViewState private var preview: Int?
    @ViewState private var hovering = false

    var body: some View {
        let value = preview ?? task.progress
        let completed = task.progress == 100
        let shape = RoundedRectangle(cornerRadius: 14)
        HStack(spacing: 10) {
            if model.canDragTasks {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelStyle.muted)
                    .frame(width: 18, height: 42)
                    .contentShape(Rectangle())
                    .gesture(reorder)
                    .help("拖动调整任务顺序")
                    .accessibilityLabel("拖动调整任务顺序")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    detailsButton(completed: completed)
                    priorityMenu
                }
                HStack(spacing: 11) {
                    ProgressInput(progress: task.progress, tint: value == 100 ? PanelStyle.green : PanelStyle.accent,
                                  label: task.details.title, preview: { preview = $0 },
                                  commit: { model.setProgress($0, for: task.id) })
                        .frame(height: 22)
                    Text("\(value)%")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(value == 100 ? PanelStyle.green : PanelStyle.muted)
                        .frame(width: 45, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .background(PanelStyle.surface, in: shape)
        .overlay {
            shape.fill(rowColor(completed)).allowsHitTesting(false)
        }
        .overlay { shape.strokeBorder(PanelStyle.line.opacity(0.30)).allowsHitTesting(false) }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .overlay(alignment: dropAfter == true ? .bottom : .top) {
            if dropAfter != nil {
                Capsule().fill(PanelStyle.accent).frame(height: 2)
                    .padding(.horizontal, 12).allowsHitTesting(false)
            }
        }
    }

    private var priorityMenu: some View {
        let priority = model.priorities.first { $0.id == task.details.priorityID }
        let tint = priority.map { PanelStyle.priorityColor($0.colorHex) } ?? PanelStyle.muted
        return Menu {
            Picker("优先级", selection: Binding(
                get: { task.details.priorityID },
                set: { model.setTaskPriority($0, for: task.id) }
            )) {
                taskPriorityOptions(model.priorities)
            }
            .pickerStyle(.inline)
            Divider()
            Button("管理优先级", action: model.startPriorities)
        } label: {
            Label {
                Text(priority?.name ?? "未设置").lineLimit(1)
                    .foregroundStyle(priority == nil ? PanelStyle.muted : PanelStyle.ink)
            } icon: {
                Image(systemName: priority == nil ? "flag" : "flag.fill")
                    .foregroundStyle(tint)
            }
            .font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 105, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("设置\(task.details.title)的优先级")
        .accessibilityValue(priority?.name ?? "未设置")
    }

    private func detailsButton(completed: Bool) -> some View {
        Button { model.startDetails(task) } label: {
            HStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.details.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(completed ? PanelStyle.muted : PanelStyle.ink)
                        .lineLimit(1)
                        .help(task.details.title)
                    if category != nil || task.details.dueAt != nil || completed {
                        metadata(completed: completed)
                    }
                    HStack(spacing: 12) {
                        timestamp("创建", at: task.createdAt)
                        if completed { timestamp("完成", at: task.completedAt) }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(PanelStyle.muted)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelStyle.muted)
                    .frame(width: 23)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开任务详情")
    }

    private func rowColor(_ completed: Bool) -> Color {
        if dropAfter != nil { return PanelStyle.accent.opacity(0.18) }
        if hovering { return PanelStyle.accent.opacity(0.08) }
        if completed { return PanelStyle.green.opacity(0.035) }
        return .clear
    }

    private func metadata(completed: Bool) -> some View {
        HStack(spacing: 9) {
            if let category {
                let color = PanelStyle.categoryColor(category.colorKey)
                HStack(spacing: 4) {
                    Circle().fill(color).frame(width: 5, height: 5)
                    Text(category.name).lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(color)
                .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
            }
            if let due = task.details.dueAt {
                let overdue = !completed && due < now
                Label(overdue ? "已逾期 · \(timeLabel(due))" : timeLabel(due), systemImage: "calendar")
                    .foregroundStyle(overdue ? PanelStyle.red : PanelStyle.muted)
                    .lineLimit(1)
            }
            if completed {
                Label("已完成", systemImage: "checkmark").foregroundStyle(PanelStyle.green)
            }
        }
        .font(.system(size: 11))
    }

    @ViewBuilder
    private func timestamp(_ title: String, at date: Date?) -> some View {
        if let date {
            Text("\(title) \(timeLabel(date))")
                .help("\(title)时间：\(date.formatted(date: .long, time: .shortened))")
        } else {
            Text("\(title)时间未知")
        }
    }

    private func timeLabel(_ date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if calendar.isDateInToday(date) { return "今天 \(time)" }
        if calendar.isDateInYesterday(date) { return "昨天 \(time)" }
        if calendar.isDateInTomorrow(date) { return "明天 \(time)" }
        let style: Date.FormatStyle = calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? .dateTime.month().day()
            : .dateTime.year().month().day()
        return "\(date.formatted(style.locale(Locale(identifier: "zh_CN")))) \(time)"
    }
}
