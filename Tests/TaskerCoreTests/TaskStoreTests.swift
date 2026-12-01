import Foundation
import Testing
@testable import TaskerCore

@Test func filteredReorderPreservesOtherPositionsAndCategoryDeletionKeepsOrder() throws {
    try withDatabase { url in
        let store = try TaskStore(url: url)
        let work = try #require(store.createCategory(name: " 工作 ").categories.first)
        let home = try #require(store.createCategory(name: "生活").categories.first { $0.id != work.id })
        let a = try add("A", to: store, category: work.id)
        let b = try add("B", to: store, category: home.id)
        let c = try add("C", to: store, category: work.id)
        let d = try add("D", to: store, category: work.id)
        _ = try store.setProgress(id: d, progress: 100)

        let filtered = try store.reorder([c, a], scope: .category(work.id), showCompleted: false)
        #expect(filtered.tasks.map(\.id) == [c, b, a, d])
        let allOpen = try store.reorder([a, c, b], scope: .all, showCompleted: false)
        #expect(allOpen.tasks.map(\.id) == [a, c, b, d])
        #expect(throws: TaskerError.invalidOrder) {
            try store.reorder([c, a, a], scope: .all, showCompleted: false)
        }
        _ = try store.deleteCategory(id: work.id)
        let reader = try TaskStore(url: url, readOnly: true)
        #expect(try reader.tasks(scope: .uncategorized).map(\.id) == [a, c, d])
        #expect(try reader.tasks().map(\.position) == [0, 1, 2, 3])
        #expect(try reader.tasks(status: .completed).map(\.id) == [d])
    }
}

@Test func activityKeepsHistoryAndUsesHalfOpenTimeRanges() throws {
    try withDatabase { url in
        var time: Int64 = 1_800_000_000_000
        let start = time
        let week: Int64 = 7 * 24 * 60 * 60 * 1_000
        let store = try TaskStore(url: url, now: { Date(timeIntervalSince1970: Double(time) / 1_000) })
        let work = try #require(store.createCategory(name: "工作").categories.first)
        #expect(throws: TaskerError.invalidTitle) { try add("  \n ", to: store) }
        let task = try add("  写报告 ", to: store, category: work.id)
        _ = try store.setProgress(id: task, progress: 75)

        time += week
        let firstCompletion = try store.setProgress(id: task, progress: 100)
        #expect(firstCompletion.tasks.first?.completedAt == Date(timeIntervalSince1970: Double(time) / 1_000))
        _ = try store.setProgress(id: task, progress: 100)
        let reopened = try store.setProgress(id: task, progress: 80)
        #expect(reopened.tasks.first?.completedAt == nil)
        time += 1_000
        _ = try store.setProgress(id: task, progress: 100)
        _ = try store.renameCategory(id: work.id, name: "项目")
        let details = TaskDetails(title: "提交报告", notes: "第一行\n第二行", categoryID: work.id)
        _ = try store.updateTask(id: task, details: details)
        _ = try store.updateTask(id: task, details: details)
        _ = try store.deleteCategory(id: work.id)

        let reader = try TaskStore(url: url, readOnly: true)
        let firstWeek = try reader.activity(fromMilliseconds: start, toMilliseconds: start + week)
        #expect(firstWeek.map(\.kind) == [.created, .progressChanged])
        #expect(firstWeek.allSatisfy { $0.title == "写报告" && $0.categoryName == "工作" })

        let secondWeek = try reader.activity(fromMilliseconds: start + week, toMilliseconds: start + week * 2,
                                            scope: .category(work.id))
        #expect(secondWeek.map(\.progressBefore) == [75, 100, 80, nil])
        #expect(secondWeek.map(\.progressAfter) == [100, 80, 100, nil])
        #expect(secondWeek.last?.changedFields == ["title", "notes"])
        #expect(secondWeek.last?.categoryName == "项目")
        let saved = try reader.task(id: task)
        #expect(saved.details.notes == "第一行\n第二行")
        #expect(saved.details.categoryID == nil)
        #expect(saved.createdAt == Date(timeIntervalSince1970: Double(start) / 1_000))
        #expect(saved.completedAt == Date(timeIntervalSince1970: Double(time) / 1_000))
        _ = try store.deleteTask(id: task)
        #expect(try reader.activity(fromMilliseconds: start, toMilliseconds: start + week * 2).isEmpty)
    }
}

@Test func writeFailuresRollBackChangesAndActivity() throws {
    try withDatabase { url in
        let store = try TaskStore(url: url)
        let a = try add("A", to: store)
        let b = try add("B", to: store)
        let c = try add("C", to: store)
        let injection = try SQLite(url: url, readOnly: false)
        try injection.script("""
            CREATE TRIGGER stop_reorder BEFORE UPDATE OF position ON tasks WHEN OLD.title = 'A'
            BEGIN SELECT RAISE(ABORT, 'test reorder failure'); END;
            CREATE TRIGGER stop_activity BEFORE INSERT ON task_events WHEN NEW.kind != 'created'
            BEGIN SELECT RAISE(ABORT, 'test activity failure'); END;
            """)

        #expect(throws: TaskerError.self) {
            try store.reorder([c, b, a], scope: .all, showCompleted: true)
        }
        #expect(throws: TaskerError.self) { try store.setProgress(id: a, progress: 100) }
        #expect(throws: TaskerError.self) { try store.updateTask(id: a, details: TaskDetails(title: "新标题")) }

        let reader = try TaskStore(url: url, readOnly: true)
        #expect(try reader.tasks().map(\.id) == [a, b, c])
        #expect(try reader.tasks().map(\.position) == [0, 1, 2])
        #expect(try reader.task(id: a).progress == 0)
        #expect(try reader.task(id: a).details.title == "A")
        #expect(try reader.activity(fromMilliseconds: 0, toMilliseconds: Int64.max).map(\.kind) ==
                [.created, .created, .created])

        try injection.script("DROP TRIGGER stop_reorder; DROP TRIGGER stop_activity;")
        #expect(try store.setProgress(id: a, progress: 100).tasks.first?.progress == 100)
    }
}

@Test func readerDoesNotInitializeDatabaseAndSeesOnlyCommittedChanges() throws {
    try withDatabase { url in
        #expect(throws: TaskerError.self) { try TaskStore(url: url, readOnly: true) }
        #expect(!FileManager.default.fileExists(atPath: url.path))

        let store = try TaskStore(url: url)
        let id = try add("原任务", to: store)
        let writer = try SQLite(url: url, readOnly: false)
        let reader = try TaskStore(url: url, readOnly: true)
        try writer.transaction(writing: true) {
            try writer.run("UPDATE tasks SET title = '已提交' WHERE id = ?", [SQLValue(id)])
            #expect(try reader.task(id: id).details.title == "原任务")
        }
        #expect(try reader.task(id: id).details.title == "已提交")
    }
}

@Test func taskStatusUpdatesReturnTheSavedRecordAndOnlyLogChanges() throws {
    try withDatabase { url in
        let store = try TaskStore(url: url)
        let task = try store.createTaskRecord(TaskDetails(title: "  核对进度  "))
        #expect(task.details.title == "核对进度")
        #expect(task.progress == 0)
        #expect(task.createdAt != nil)
        #expect(try store.updateTaskStatus(id: task.id, to: .progress(75)).progress == 75)
        #expect(try store.updateTaskStatus(id: task.id, to: .open).progress == 75)
        #expect(try store.updateTaskStatus(id: task.id, to: .completed).progress == 100)
        #expect(try store.updateTaskStatus(id: task.id, to: .completed).progress == 100)
        #expect(try store.updateTaskStatus(id: task.id, to: .open) == task)
        let events = try store.activity(fromMilliseconds: 0, toMilliseconds: Int64.max)
        #expect(events.map(\.kind) == [.created, .progressChanged, .progressChanged, .progressChanged])
        #expect(events.compactMap(\.progressAfter) == [75, 100, 0])
    }
}

@Test func taskDatesMigrateAndCanBeEditedWithoutChangingHistoricalEvents() throws {
    try withDatabase { url in
        let created = Date(timeIntervalSince1970: 1_800_000_000.123)
        let completed = created.addingTimeInterval(100)
        let editedAt = completed.addingTimeInterval(100)
        var time = created
        let id = try { () -> UUID in
            let store = try TaskStore(url: url, now: { time })
            let task = try store.createTaskRecord(TaskDetails(title: "补录时间"))
            time = completed
            _ = try store.updateTaskStatus(id: task.id, to: .completed)
            return task.id
        }()
        let legacy = try SQLite(url: url, readOnly: false)
        try legacy.script("""
            DROP TABLE reports;
            ALTER TABLE tasks DROP COLUMN created_at;
            ALTER TABLE tasks DROP COLUMN completed_at;
            PRAGMA user_version = 2;
            """)

        let reader = try TaskStore(url: url, readOnly: true)
        let original = try reader.task(id: id)
        #expect(original.createdAt == created)
        #expect(original.completedAt == completed)

        time = editedAt
        let store = try TaskStore(url: url, now: { time })
        #expect(try reader.task(id: id) == original)
        let correctedCreation = created.addingTimeInterval(-60)
        let correctedCompletion = completed.addingTimeInterval(-30)
        _ = try store.updateTask(id: id, details: original.details, createdAt: correctedCreation,
                                 completedAt: correctedCompletion)
        _ = try store.updateTask(id: id, details: original.details, createdAt: correctedCreation,
                                 completedAt: correctedCompletion)
        let saved = try reader.task(id: id)
        #expect(saved.createdAt == correctedCreation)
        #expect(saved.completedAt == correctedCompletion)
        let events = try reader.activity(fromMilliseconds: 0, toMilliseconds: Int64.max)
        #expect(events.map(\.occurredAt) == [created, completed, editedAt])
        #expect(events.last?.changedFields == ["created_at", "completed_at"])
        #expect(try store.updateTaskStatus(id: id, to: .completed).completedAt == correctedCompletion)
        #expect(try store.updateTaskStatus(id: id, to: .open).completedAt == nil)
        #expect(throws: TaskerError.taskNotCompleted) {
            try store.updateTask(id: id, details: original.details, completedAt: correctedCompletion)
        }
        #expect(try store.updateTaskStatus(id: id, to: .completed).completedAt == editedAt)
        #expect(try reader.task(id: id).createdAt == correctedCreation)
    }
}

@Test func priorityChangesPreserveTaskPositionsAndClearAssignmentsOnDeletion() throws {
    try withDatabase { url in
        let store = try TaskStore(url: url)
        let initial = try store.snapshot()
        let high = try #require(initial.priorities.first)
        let normal = try add("普通任务", to: store)
        let first = try store.createTaskRecord(TaskDetails(title: "首要任务", priorityID: high.id))
        let second = try add("另一任务", to: store)

        _ = try store.setTaskPriority(id: second, priorityID: high.id)
        #expect(throws: TaskerError.invalidOrder) {
            try store.reorder([first.id, normal, second], scope: .all, showCompleted: true, groupedByPriority: true)
        }
        let reordered = try store.reorder([normal, second, first.id], scope: .all, showCompleted: true,
                                          groupedByPriority: true)
        #expect(reordered.tasks.map(\.id) == [normal, second, first.id])

        _ = try store.savePriority(id: high.id, name: "  紧急  ", colorHex: "aa0033")
        _ = try store.movePriority(id: high.id, up: false)
        let reader = try TaskStore(url: url, readOnly: true)
        let saved = try reader.snapshot()
        #expect(saved.priorities[1].id == high.id)
        #expect(saved.priorities[1].name == "紧急")
        #expect(saved.priorities[1].colorHex == "AA0033")
        #expect(try reader.task(id: first.id).details.priorityID == high.id)

        let deleted = try store.deletePriority(id: high.id)
        #expect(deleted.tasks.map(\.id) == [normal, second, first.id])
        #expect(deleted.tasks.allSatisfy { $0.details.priorityID == nil })
        #expect(throws: TaskerError.priorityNotFound) {
            try store.setTaskPriority(id: normal, priorityID: high.id)
        }
    }
}

@Test func combinedSortingUsesLaterRulesForTiesAndKeepsMissingValuesLast() throws {
    try withDatabase { url in
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        let store = try TaskStore(url: url, now: { time })
        let priorities = try store.snapshot().priorities
        let high = try #require(priorities.first)
        let low = try #require(priorities.last)
        let oldHigh = try store.createTaskRecord(TaskDetails(title: "旧高", priorityID: high.id))
        time.addTimeInterval(60)
        let newHigh = try store.createTaskRecord(TaskDetails(title: "新高", priorityID: high.id))
        let newLow = try store.createTaskRecord(TaskDetails(title: "新低", priorityID: low.id))
        let unset = try store.createTaskRecord(TaskDetails(title: "未设"))
        time.addTimeInterval(60)
        _ = try store.setProgress(id: newLow.id, progress: 100)
        time.addTimeInterval(60)
        let tasks = try store.setProgress(id: oldHigh.id, progress: 100).tasks

        let priority = TaskSortRule(.priority, .descending)
        let creation = TaskSortRule(.creationTime, .descending)
        let completion = TaskSortRule(.completionTime, .ascending)
        #expect(TaskSortRule.sorted(tasks, by: [priority, creation, completion], priorities: priorities).map(\.id) ==
                [newHigh.id, oldHigh.id, newLow.id, unset.id])
        #expect(TaskSortRule.sorted(tasks, by: [completion, creation, priority], priorities: priorities).map(\.id) ==
                [newLow.id, oldHigh.id, newHigh.id, unset.id])
        #expect(TaskSortRule.sorted(tasks, by: [TaskSortRule(.priority, .ascending), creation],
                                    priorities: priorities).map(\.id) ==
                [newLow.id, newHigh.id, oldHigh.id, unset.id])
        #expect(TaskSortRule.sorted(tasks, by: [TaskSortRule(.creationTime, .ignored)],
                                    priorities: priorities).map(\.id) == tasks.map(\.id))
    }
}

@Test func reportsKeepPeriodStatusAndUseSavedCompletionTime() throws {
    try withDatabase { url in
        let iso = ISO8601DateFormatter()
        func date(_ value: String) throws -> Date { try #require(iso.date(from: value + "+08:00")) }
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let sunday = try date("2026-11-15T18:00:00")
        let monday = try date("2026-11-16T00:00:00")
        var time = try date("2026-11-15T10:00:00")
        let store = try TaskStore(url: url, now: { time })
        let work = try #require(store.createCategory(name: "工作").categories.first)
        let review = try add("核对数据", to: store, category: work.id)
        _ = try add("另一分类的任务", to: store)
        _ = try store.setProgress(id: review, progress: 60)
        time = sunday
        _ = try store.setProgress(id: review, progress: 100)
        let correctedTime = sunday.addingTimeInterval(-1_800)
        _ = try store.updateTask(id: review, details: store.task(id: review).details, completedAt: correctedTime)
        let corrected = try store.report(.day, containing: sunday, timeZone: zone, scope: .category(work.id))
        #expect(corrected.text(scopeName: "工作").contains("核对数据｜已完成｜完成时间：2026-11-15 17:30"))
        #expect(corrected.entries.count == 1)

        time = monday
        _ = try store.setProgress(id: review, progress: 80)
        let previousWeek = try store.report(.week, containing: sunday, timeZone: zone, scope: .category(work.id))
        #expect(previousWeek.entries.map(\.progress) == [100])
        #expect(previousWeek.entries.first?.completedAt == sunday)
        #expect(previousWeek.text(scopeName: "工作").contains("日期：2026-11-09 至 2026-11-15"))
        let newWeek = try store.report(.week, containing: monday, timeZone: zone)
        #expect(newWeek.entries.map(\.progress) == [80])
        let quarter = try store.report(.quarter, containing: monday, timeZone: zone)
        #expect(quarter.entries.count == 2)
        #expect(quarter.text(scopeName: "全部").contains("日期：2026-10-01 至 2026-12-31"))
        #expect(quarter.text(scopeName: "全部").contains("核对数据｜进行中（80%）｜曾于 2026-11-15 18:00 完成，后重新打开"))

        let empty = try store.report(.day, containing: monday.addingTimeInterval(86_400), timeZone: zone)
        #expect(empty.text(scopeName: "全部").contains("本期暂无任务记录。"))
    }
}

@Test func reportPeriodsFollowLocalCalendarAcrossClockAndYearChanges() throws {
    let iso = ISO8601DateFormatter()
    let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let daylightSavingDay = try #require(iso.date(from: "2026-03-08T20:00:00Z"))
    let day = try #require(TaskReportPeriod.day.interval(containing: daylightSavingDay, timeZone: zone))
    #expect(day.duration == 23 * 3_600)

    let newYear = try #require(iso.date(from: "2026-01-01T20:00:00Z"))
    let week = try #require(TaskReportPeriod.week.interval(containing: newYear, timeZone: zone))
    #expect(iso.string(from: week.start) == "2025-12-29T08:00:00Z")
    #expect(iso.string(from: week.end) == "2026-01-05T08:00:00Z")
}

private func add(_ title: String, to store: TaskStore, category: UUID? = nil) throws -> UUID {
    try #require(store.createTask(TaskDetails(title: title, categoryID: category)).tasks.last).id
}

private func withDatabase(_ test: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try test(directory.appending(path: "tasks.sqlite3"))
}
