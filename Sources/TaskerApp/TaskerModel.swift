import Foundation
import SwiftUI
import TaskerCore

@MainActor
final class TaskerModel: ObservableObject {
    enum Page: Equatable {
        case list, create, details(UUID), categories, priorities, report
    }

    enum BrowseMode {
        case list, calendar
    }

    enum CalendarFilter {
        case completed, created

        var timestamp: KeyPath<TaskRecord, Date?> {
            switch self {
            case .completed: return \.completedAt
            case .created: return \.createdAt
            }
        }
    }

    struct Confirmation {
        var title: String
        var message: String
        var delete: () -> Void
    }

    @Published var page: Page = .list {
        didSet {
            if page != oldValue { onPageChanged?() }
        }
    }
    @Published var createDraft = TaskDetails()
    @Published var editDraft = TaskDetails()
    @Published var editedCreatedAt: Date?
    @Published var editedCompletedAt: Date?
    @Published var categoryDraft = ""
    @Published var editingCategory: UUID?
    @Published var showMoreMenu = false
    @Published var confirmation: Confirmation?
    @Published var errorMessage: String?
    @Published private(set) var isReady = false
    @Published private(set) var tasks: [TaskRecord] = []
    @Published private(set) var categories: [TaskerCore.Category] = []
    @Published private(set) var priorities: [TaskPriority] = []
    @Published private(set) var scope: TaskScope = .all
    @Published private(set) var showCompleted = false
    @Published var browseMode: BrowseMode = .list
    @Published var calendarDate: Date?
    @Published var calendarFilter: CalendarFilter = .completed
    @Published private(set) var sortRules: [TaskSortRule] = []
    @Published private(set) var iconPreference = true
    @Published private(set) var isPanelPinned = false
    @Published var listShortcutError: Int32?
    @Published var createShortcutError: Int32?
    @Published var focusRequest = 0

    let reportWorkspace = TaskReportWorkspace()

    var onPageChanged: (() -> Void)?
    var onIconVisibilityChanged: (() -> Void)?
    var onPanelPinChanged: (() -> Void)?
    var onClosePanel: (() -> Void)?
    var onQuit: (() -> Void)?

    private let defaults = UserDefaults.standard
    private var completedPreferences: [String: Bool]
    private var store: TaskStore?
    private var createReturnPage: Page = .list
    private var hasCreateDraft = false

    init() {
        completedPreferences = defaults.dictionary(forKey: "showCompletedByScope") as? [String: Bool] ?? [:]
        iconPreference = defaults.object(forKey: "menuBarIconVisible") as? Bool ?? true
        scope = defaults.string(forKey: "selectedScope").flatMap(TaskScope.init(preferenceKey:)) ?? .all
        showCompleted = completedPreferences[scope.preferenceKey] ?? false
        if let data = defaults.data(forKey: "taskSortRules"),
           let saved = try? JSONDecoder().decode([TaskSortRule].self, from: data),
           saved.count == TaskSortRule.Field.allCases.count,
           Set(saved.map(\.field)) == Set(TaskSortRule.Field.allCases) {
            sortRules = saved
        } else {
            let previous = defaults.string(forKey: "taskSortOrder").flatMap(TaskSortRule.Field.init(rawValue:))
                ?? .priority
            sortRules = [TaskSortRule(previous, .descending)] + TaskSortRule.Field.allCases
                .filter { $0 != previous }.map { TaskSortRule($0, .ignored) }
        }
    }

    var isIconVisible: Bool { iconPreference || listShortcutError != nil }

    func visibleTasks(calendar: Calendar, selectedDate: Date) -> [TaskRecord] {
        let filtered: [TaskRecord]
        switch browseMode {
        case .list:
            filtered = listTasks
        case .calendar:
            let timestamp = calendarFilter.timestamp
            filtered = tasks.filter { task in
                guard scope.includes(task.details.categoryID), let date = task[keyPath: timestamp] else { return false }
                return calendar.isDate(date, inSameDayAs: selectedDate)
            }
        }
        return TaskSortRule.sorted(filtered, by: sortRules, priorities: priorities)
    }

    private var listTasks: [TaskRecord] {
        tasks.filter { scope.includes($0.details.categoryID) && (showCompleted || $0.progress < 100) }
    }

    var canDragTasks: Bool {
        browseMode == .list && !sortRules.contains { $0.field != .priority && $0.direction != .ignored }
    }

    func sharesManualOrder(_ lhs: TaskRecord, _ rhs: TaskRecord) -> Bool {
        !sortsByPriority || lhs.details.priorityID == rhs.details.priorityID
    }

    private var sortsByPriority: Bool {
        sortRules.contains { $0.field == .priority && $0.direction != .ignored }
    }

    func load() {
        do {
            let store = try self.store ?? TaskStore()
            apply(try store.snapshot())
            self.store = store
            isReady = true
            errorMessage = nil
        } catch {
            errorMessage = "无法读取任务。\(error.localizedDescription)"
        }
    }

    func select(_ scope: TaskScope) {
        self.scope = scope
        showCompleted = completedPreferences[scope.preferenceKey] ?? false
        defaults.set(scope.preferenceKey, forKey: "selectedScope")
    }

    func setShowCompleted(_ enabled: Bool) {
        showCompleted = enabled
        completedPreferences[scope.preferenceKey] = enabled
        defaults.set(completedPreferences, forKey: "showCompletedByScope")
    }

    func cycleSortDirection(_ field: TaskSortRule.Field) {
        guard let index = sortRules.firstIndex(where: { $0.field == field }) else { return }
        switch sortRules[index].direction {
        case .ignored: sortRules[index].direction = .descending
        case .descending: sortRules[index].direction = .ascending
        case .ascending: sortRules[index].direction = .ignored
        }
        saveSortRules()
    }

    func moveSortRule(_ field: TaskSortRule.Field, to index: Int) {
        guard let source = sortRules.firstIndex(where: { $0.field == field }),
              sortRules.indices.contains(index), source != index else { return }
        var rules = sortRules
        let rule = rules.remove(at: source)
        rules.insert(rule, at: index)
        sortRules = rules
        saveSortRules()
    }

    private func saveSortRules() {
        if let data = try? JSONEncoder().encode(sortRules) { defaults.set(data, forKey: "taskSortRules") }
    }

    func toggleIcon() {
        guard listShortcutError == nil else { return }
        iconPreference.toggle()
        defaults.set(iconPreference, forKey: "menuBarIconVisible")
        showMoreMenu = false
        onIconVisibilityChanged?()
    }

    func showList() {
        showMoreMenu = false
        confirmation = nil
        page = .list
    }

    func startCreate() {
        guard isReady else { return }
        if !hasCreateDraft {
            createDraft = TaskDetails(categoryID: scope.categoryID)
            hasCreateDraft = true
        }
        showMoreMenu = false
        confirmation = nil
        if page != .create { createReturnPage = page }
        page = .create
        focusRequest += 1
    }

    func returnFromCreate() {
        page = createReturnPage
    }

    func togglePanelPin() {
        isPanelPinned.toggle()
        onPanelPinChanged?()
    }

    func startDetails(_ task: TaskRecord) {
        editDraft = task.details
        editedCreatedAt = nil
        editedCompletedAt = nil
        page = .details(task.id)
        focusRequest += 1
    }

    func startCategories() {
        categoryDraft = ""
        editingCategory = nil
        page = .categories
    }

    func startPriorities() {
        showMoreMenu = false
        errorMessage = nil
        page = .priorities
    }

    func startReport() {
        guard isReady, let store else { return }
        showMoreMenu = false
        reportWorkspace.openEditor(store: store, scope: scope, scopeName: reportScopeName,
                                   date: browseMode == .calendar ? calendarDate ?? .now : .now)
        page = .report
    }

    func startReportHistory() {
        guard isReady, let store else { return }
        showMoreMenu = false
        // Prepare a selection so the editor is also available when history is opened first.
        if reportWorkspace.context == nil {
            reportWorkspace.openEditor(store: store, scope: scope, scopeName: reportScopeName,
                                       date: browseMode == .calendar ? calendarDate ?? .now : .now)
        }
        reportWorkspace.openHistory(store: store)
        page = .report
    }

    private var reportScopeName: String {
        switch scope {
        case .all: return "全部"
        case .uncategorized: return "未分类"
        case let .category(id): return categories.first { $0.id == id }?.name ?? "未命名分类"
        }
    }

    func cancelTaskForm() {
        if page == .create {
            createDraft = TaskDetails()
            hasCreateDraft = false
        }
        editDraft = TaskDetails()
        editedCreatedAt = nil
        editedCompletedAt = nil
        showList()
    }

    func saveTask() {
        switch page {
        case .create:
            guard change({ try $0.createTask(createDraft) }) else { return }
        case let .details(id):
            guard change({ try $0.updateTask(id: id, details: editDraft, createdAt: editedCreatedAt,
                                             completedAt: editedCompletedAt) }) else { return }
        default:
            return
        }
        cancelTaskForm()
    }

    func deleteTask(_ id: UUID) {
        confirmation = Confirmation(title: "删除任务？", message: "此任务及其活动记录将一并删除。") { [weak self] in
            guard let self, self.change({ try $0.deleteTask(id: id) }) else { return }
            self.cancelTaskForm()
        }
    }

    func setProgress(_ value: Int, for id: UUID) {
        _ = change { try $0.setProgress(id: id, progress: value) }
    }

    func setTaskPriority(_ priorityID: UUID?, for id: UUID) {
        _ = change { try $0.setTaskPriority(id: id, priorityID: priorityID) }
    }

    func moveTask(_ id: UUID, relativeTo target: UUID, after: Bool) -> Bool {
        guard canDragTasks, id != target else { return false }
        let visible = listTasks
        guard let task = visible.first(where: { $0.id == id }) else { return false }
        var reordered = visible.filter { sharesManualOrder(task, $0) && $0.id != id }.map(\.id)
        guard let destination = reordered.firstIndex(of: target) else { return false }
        reordered.insert(id, at: destination + (after ? 1 : 0))
        var iterator = reordered.makeIterator()
        let order = visible.map { sharesManualOrder(task, $0) ? iterator.next() ?? $0.id : $0.id }
        return change { try $0.reorder(order, scope: scope, showCompleted: showCompleted,
                                      groupedByPriority: sortsByPriority) }
    }

    func savePriority(id: UUID?, name: String, colorHex: String) -> Bool {
        change { try $0.savePriority(id: id, name: name, colorHex: colorHex) }
    }

    func movePriority(_ id: UUID, up: Bool) {
        _ = change { try $0.movePriority(id: id, up: up) }
    }

    func deletePriority(_ priority: TaskPriority, onDeleted: @escaping () -> Void) {
        confirmation = Confirmation(
            title: "删除「\(priority.name)」？",
            message: "使用此优先级的任务将改为「未设置」。"
        ) { [weak self] in
            guard let self, self.change({ try $0.deletePriority(id: priority.id) }) else { return }
            onDeleted()
        }
    }

    func saveCategory() {
        let id = editingCategory
        guard change({ store in
            if let id { return try store.renameCategory(id: id, name: categoryDraft) }
            return try store.createCategory(name: categoryDraft)
        }) else { return }
        categoryDraft = ""
        editingCategory = nil
    }

    func deleteCategory(_ category: TaskerCore.Category) {
        confirmation = Confirmation(
            title: "删除「\(category.name)」？",
            message: "此分类中的任务将移入「未分类」，并保留原有优先级。"
        ) { [weak self] in
            guard let self, self.change({ try $0.deleteCategory(id: category.id) }) else { return }
            if self.editingCategory == category.id {
                self.editingCategory = nil
                self.categoryDraft = ""
            }
        }
    }

    func escape() {
        if showMoreMenu { showMoreMenu = false }
        else if confirmation != nil { confirmation = nil }
        else if page == .report { showList() }
        else { onClosePanel?() }
    }

    private func change(_ operation: (TaskStore) throws -> TaskSnapshot) -> Bool {
        guard let store else { return false }
        do {
            apply(try operation(store))
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription + " 请重试。"
            return false
        }
    }

    private func apply(_ snapshot: TaskSnapshot) {
        tasks = snapshot.tasks
        priorities = snapshot.priorities
        let ids = Set(snapshot.categories.map(\.id))
        categories = snapshot.categories
        if let id = scope.categoryID, !ids.contains(id) { select(.all) }
        completedPreferences = completedPreferences.filter { key, _ in
            guard let scope = TaskScope(preferenceKey: key) else { return false }
            return scope.categoryID.map(ids.contains) ?? true
        }
        defaults.set(completedPreferences, forKey: "showCompletedByScope")
        if let id = createDraft.categoryID, !ids.contains(id) { createDraft.categoryID = nil }
        if let id = editDraft.categoryID, !ids.contains(id) { editDraft.categoryID = nil }
        let priorityIDs = Set(priorities.map(\.id))
        if let id = createDraft.priorityID, !priorityIDs.contains(id) { createDraft.priorityID = nil }
        if let id = editDraft.priorityID, !priorityIDs.contains(id) { editDraft.priorityID = nil }
    }
}
