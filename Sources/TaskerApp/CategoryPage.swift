import SwiftUI
import TaskerCore

struct CategoryPage: View {
    @ObservedObject var model: TaskerModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "管理分类", draggable: true) {
                Button(action: model.showList) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                }
                .panelButton(shape: .circle)
                .accessibilityLabel("返回任务列表")
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("分类名称", text: $model.categoryDraft)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit { if validName { model.saveCategory() } }
                    if model.editingCategory != nil {
                        Button("取消", action: clearEdit).panelButton()
                    }
                    Button(model.editingCategory == nil ? "新建分类" : "保存名称", action: model.saveCategory)
                        .panelButton(prominent: true)
                        .disabled(!validName)
                }
                if let error = model.errorMessage { PanelError(message: error) }
                Group {
                    if model.categories.isEmpty {
                        Text("暂无自建分类")
                            .foregroundStyle(PanelStyle.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(model.categories) { category in
                                    row(category)
                                    if category.id != model.categories.last?.id { Divider() }
                                }
                            }
                        }
                    }
                }
                .background(PanelStyle.surface, in: RoundedRectangle(cornerRadius: 17))
                .clipShape(RoundedRectangle(cornerRadius: 17))
            }
            .padding(25)
        }
        .onAppear { nameFocused = true }
    }

    private var validName: Bool {
        !model.categoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func clearEdit() {
        model.editingCategory = nil
        model.categoryDraft = ""
        nameFocused = true
    }

    private func row(_ category: TaskerCore.Category) -> some View {
        HStack(spacing: 9) {
            Circle().fill(PanelStyle.categoryColor(category.colorKey)).frame(width: 8, height: 8)
            Text(category.name).lineLimit(1)
            Spacer()
            Button("改名") {
                model.editingCategory = category.id
                model.categoryDraft = category.name
                nameFocused = true
            }
            .panelButton()
            .accessibilityLabel("重命名\(category.name)")
            Button(role: .destructive) { model.deleteCategory(category) } label: {
                Image(systemName: "trash").foregroundStyle(PanelStyle.red)
            }
            .panelButton()
            .accessibilityLabel("删除\(category.name)")
        }
        .padding(.horizontal, 13)
        .frame(height: 51)
    }
}
