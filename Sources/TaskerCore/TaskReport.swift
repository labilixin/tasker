import Foundation

public enum TaskReportPeriod: String, CaseIterable {
    case day = "日报"
    case week = "周报"
    case quarter = "季报"

    public func interval(containing date: Date, timeZone: TimeZone) -> DateInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let component: Calendar.Component
        switch self {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .quarter: component = .quarter
        }
        return calendar.dateInterval(of: component, for: date)
    }
}

public struct TaskReport {
    public struct Entry: Equatable {
        public let title: String
        public let progress: Int
        public let completedAt: Date?
        public let reopenedAfter: Date?
    }

    public let period: TaskReportPeriod
    public let interval: DateInterval
    public let entries: [Entry]
    public let timeZone: TimeZone

    public func text(scopeName: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let start = formatter.string(from: interval.start)
        // The interval ends at the start of the next period.
        let lastDay = formatter.string(from: interval.end.addingTimeInterval(-1))
        let dates = start == lastDay ? start : "\(start) 至 \(lastDay)"
        var lines = [period.rawValue, "日期：\(dates)", "分类：\(singleLine(scopeName))"]
        guard !entries.isEmpty else {
            return (lines + ["", "本期暂无任务记录。"]).joined(separator: "\n")
        }

        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        for (heading, tasks) in [("已完成", entries.filter { $0.progress == 100 }),
                                 ("未完成", entries.filter { $0.progress < 100 })] {
            lines += ["", "\(heading)（\(tasks.count) 项）"]
            for (index, entry) in tasks.enumerated() {
                let status: String
                switch entry.progress {
                case 100: status = "已完成"
                case 0: status = "未开始（0%）"
                default: status = "进行中（\(entry.progress)%）"
                }
                var line = "\(index + 1). \(singleLine(entry.title))｜\(status)"
                if entry.progress == 100 {
                    let time = entry.completedAt.map(formatter.string) ?? "未记录"
                    line += "｜完成时间：\(time)"
                } else if let completedAt = entry.reopenedAfter {
                    line += "｜曾于 \(formatter.string(from: completedAt)) 完成，后重新打开"
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    private func singleLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
