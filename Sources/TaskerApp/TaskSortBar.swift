import SwiftUI
import TaskerCore

struct TaskSortBar: View {
    @ObservedObject var model: TaskerModel
    @GestureState private var drag: Drag?

    private struct Drag {
        let field: TaskSortRule.Field
        let offset: CGFloat
    }

    private let width: CGFloat = 89
    private let spacing: CGFloat = 5

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(model.sortRules.enumerated()), id: \.element.id) { index, rule in
                tag(rule, at: index)
            }
        }
        .coordinateSpace(name: "sort-tags")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("排序规则")
    }

    private func tag(_ rule: TaskSortRule, at index: Int) -> some View {
        let active = rule.direction != .ignored
        let dragging = drag?.field == rule.field
        return HStack(spacing: 5) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 8))
                .foregroundStyle(PanelStyle.muted)
            Text(rule.field.label)
                .fixedSize()
            Image(systemName: rule.direction.icon)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 10)
        }
        .font(.system(size: 11, weight: .semibold))
        .frame(width: width, height: 28)
        .foregroundStyle(active ? PanelStyle.ink : PanelStyle.muted)
        .background(active ? PanelStyle.accent.opacity(dragging ? 0.28 : 0.13) : PanelStyle.surface,
                    in: Capsule())
        .overlay { Capsule().strokeBorder(PanelStyle.line.opacity(0.30)).allowsHitTesting(false) }
        .contentShape(Capsule())
        .focusable(interactions: .activate)
        .onKeyPress(.space) {
            model.cycleSortDirection(rule.field)
            return .handled
        }
        .help("\(rule.field.label) · \(rule.direction.label)\n点击切换方向，拖动调整先后顺序")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(rule.field.label)
        .accessibilityValue(rule.direction.label)
        .accessibilityHint("点击切换排序方向")
        .accessibilityAction { model.cycleSortDirection(rule.field) }
        .accessibilityAction(named: Text("提前")) { model.moveSortRule(rule.field, to: index - 1) }
        .accessibilityAction(named: Text("延后")) { model.moveSortRule(rule.field, to: index + 1) }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("sort-tags"))
                .exclusively(before: TapGesture())
                .updating($drag) { gesture, state, _ in
                    if case let .first(value) = gesture {
                        state = Drag(field: rule.field, offset: value.translation.width)
                    }
                }
                .onEnded { gesture in
                    switch gesture {
                    case let .first(value):
                        withAnimation(.easeOut(duration: 0.15)) {
                            model.moveSortRule(rule.field, to: destination(from: index, offset: value.translation.width))
                        }
                    case .second:
                        model.cycleSortDirection(rule.field)
                    }
                }
        )
        .offset(x: offset(at: index))
        .zIndex(dragging ? 1 : 0)
    }

    private func destination(from source: Int, offset: CGFloat) -> Int {
        let steps = Int((offset / (width + spacing)).rounded())
        return min(max(0, source + steps), model.sortRules.count - 1)
    }

    private func offset(at index: Int) -> CGFloat {
        guard let drag, let source = model.sortRules.firstIndex(where: { $0.field == drag.field }) else { return 0 }
        let stride = width + spacing
        if index == source {
            return min(max(drag.offset, -CGFloat(source) * stride),
                       CGFloat(model.sortRules.count - 1 - source) * stride)
        }
        let target = destination(from: source, offset: drag.offset)
        if index > source && index <= target { return -stride }
        if index < source && index >= target { return stride }
        return 0
    }
}

private extension TaskSortRule.Field {
    var label: String {
        switch self {
        case .priority: return "优先级"
        case .creationTime: return "创建时间"
        case .completionTime: return "完成时间"
        }
    }
}

private extension TaskSortRule.Direction {
    var label: String {
        switch self {
        case .ascending: return "升序"
        case .descending: return "降序"
        case .ignored: return "忽略"
        }
    }

    var icon: String {
        switch self {
        case .ascending: return "arrow.up"
        case .descending: return "arrow.down"
        case .ignored: return "minus"
        }
    }
}
