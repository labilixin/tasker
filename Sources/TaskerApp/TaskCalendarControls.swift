import SwiftUI

struct TaskCalendarControls: View {
    @Binding var date: Date
    @Binding var filter: TaskerModel.CalendarFilter
    @ViewState private var calendarReset = 0

    private let locale = Locale(identifier: "zh_CN")

    var body: some View {
        HStack(spacing: 18) {
            DatePicker("选择日期", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .environment(\.locale, locale)
                .fixedSize()
                .id(calendarReset)
            VStack(alignment: .leading, spacing: 10) {
                Text(date.formatted(.dateTime.year().month().day().locale(locale)))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Picker("任务日期类型", selection: $filter) {
                    Text("当日完成").tag(TaskerModel.CalendarFilter.completed)
                    Text("当日创建").tag(TaskerModel.CalendarFilter.created)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("今天") {
                    date = .now
                    calendarReset += 1
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
