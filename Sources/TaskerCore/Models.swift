import Foundation

public struct Category: Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let colorKey: String
}

public struct TaskPriority: Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let colorHex: String
    public let position: Int64
}

public struct TaskDetails: Equatable {
    public var title: String
    public var notes: String
    public var dueAt: Date?
    public var categoryID: UUID?
    public var priorityID: UUID?

    public init(title: String = "", notes: String = "", dueAt: Date? = nil, categoryID: UUID? = nil,
                priorityID: UUID? = nil) {
        self.title = title
        self.notes = notes
        self.dueAt = dueAt
        self.categoryID = categoryID
        self.priorityID = priorityID
    }
}

public struct TaskRecord: Identifiable, Equatable {
    public let id: UUID
    public let details: TaskDetails
    public let categoryName: String?
    public let progress: Int
    public let position: Int64
    public let createdAt: Date?
    public let completedAt: Date?
}

public enum TaskStatus: String {
    case all, open, completed
}

public enum TaskProgressUpdate {
    case open, completed, progress(Int)
}

public enum TaskScope: Equatable {
    case all, uncategorized, category(UUID)

    public init?(preferenceKey: String) {
        switch preferenceKey {
        case "all": self = .all
        case "uncategorized": self = .uncategorized
        default:
            guard preferenceKey.hasPrefix("category:"),
                  let id = UUID(uuidString: String(preferenceKey.dropFirst("category:".count))) else { return nil }
            self = .category(id)
        }
    }

    public var categoryID: UUID? {
        if case let .category(id) = self { return id }
        return nil
    }

    public var preferenceKey: String {
        switch self {
        case .all: return "all"
        case .uncategorized: return "uncategorized"
        case let .category(id): return "category:\(id.uuidString)"
        }
    }

    public func includes(_ id: UUID?) -> Bool {
        switch self {
        case .all: return true
        case .uncategorized: return id == nil
        case let .category(categoryID): return id == categoryID
        }
    }
}

public struct TaskEvent {
    public enum Kind: String {
        case created
        case updated
        case progressChanged = "progress_changed"
    }

    public let id: Int64
    public let taskID: UUID
    public let occurredAt: Date
    public let kind: Kind
    public let title: String
    public let categoryID: UUID?
    public let categoryName: String?
    public let progressBefore: Int?
    public let progressAfter: Int?
    public let changedFields: [String]?
}

public struct TaskSnapshot {
    public let tasks: [TaskRecord]
    public let categories: [Category]
    public let priorities: [TaskPriority]
}

public enum TaskerError: LocalizedError, Equatable {
    case database(String)
    case unsupportedVersion(Int64)
    case invalidTitle
    case invalidCategoryName
    case duplicateCategory
    case invalidProgress
    case invalidTaskDate
    case taskNotCompleted
    case invalidOrder
    case taskNotFound
    case categoryNotFound
    case invalidPriorityName
    case duplicatePriority
    case invalidPriorityColor
    case priorityNotFound
    case reportNotFound
    case reportAlreadyExists
    case reportChanged
    case emptyReport

    public var errorDescription: String? {
        switch self {
        case let .database(message): return "数据库错误（\(message)）"
        case let .unsupportedVersion(version): return "不支持的数据库版本（\(version)）"
        case .invalidTitle: return "请输入任务标题。"
        case .invalidCategoryName: return "请输入分类名称，且名称不能为「全部」或「未分类」。"
        case .duplicateCategory: return "分类名称已存在。"
        case .invalidProgress: return "任务进度必须在 0 到 100 之间。"
        case .invalidTaskDate: return "请输入有效的任务时间。"
        case .taskNotCompleted: return "任务尚未完成，无法保存完成时间。"
        case .invalidOrder: return "任务列表已变化，请重新拖动。"
        case .taskNotFound: return "该任务已不存在。"
        case .categoryNotFound: return "该分类已不存在。"
        case .invalidPriorityName: return "请输入优先级名称。"
        case .duplicatePriority: return "优先级名称已存在。"
        case .invalidPriorityColor: return "请选择有效的优先级颜色。"
        case .priorityNotFound: return "该优先级已不存在。"
        case .reportNotFound: return "该报告已不存在。"
        case .reportAlreadyExists: return "此周期和分类已有报告，请从历史报告打开后编辑。"
        case .reportChanged: return "报告已在其他窗口中修改。请先复制草稿，点击「还原已保存」后再编辑。"
        case .emptyReport: return "报告内容不能为空。"
        }
    }
}
