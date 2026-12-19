import SwiftUI
import MathEditorCore

struct KeyboardLayoutView: View {
    @State private var layout: KeyboardLayout
    @State private var adding = false
    @State private var sample = ""
    private let store = KeyboardLayoutStore.shared

    init() {
        _layout = State(initialValue: KeyboardLayoutStore.shared.load())
    }

    var body: some View {
        Form {
            Section("启用与试打") {
                Text("系统设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → 知序数学，需要按键音时开启「允许完全访问」。输入时长按地球键切换。")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("试打公式", text: $sample, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if !KeyboardLayoutStore.isSharedAvailable {
                Section {
                    Label("当前签名未启用设置共享，系统键盘使用基础布局并隐藏常用键行。",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(layout.shortcuts) { shortcut in
                    Text(shortcut.label)
                }
                .onDelete { offsets in
                    layout.shortcuts.remove(atOffsets: offsets)
                }
                .onMove { offsets, destination in
                    layout.shortcuts.move(fromOffsets: offsets, toOffset: destination)
                }
                Button {
                    adding = true
                } label: {
                    Label("添加常用键", systemImage: "plus")
                }
                .disabled(layout.shortcuts.count >= 6)
            } header: {
                Text("常用键")
            } footer: {
                Text("最多 6 个，可拖动排序，显示在键区上方的常用键行。")
            }
            Section {
                ForEach(layout.categories, id: \.self) { category in
                    HStack {
                        Text(category.title)
                        Spacer()
                        if layout.categories.count > 1 {
                            Button(role: .destructive) {
                                remove(category)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .onMove { offsets, destination in
                    layout.categories.move(fromOffsets: offsets, toOffset: destination)
                }
                if !hiddenCategories.isEmpty {
                    Menu {
                        ForEach(hiddenCategories, id: \.self) { category in
                            Button(category.title) {
                                layout.categories.append(category)
                            }
                        }
                    } label: {
                        Label("添加分类", systemImage: "plus")
                    }
                }
                Picker("默认页", selection: $layout.defaultCategory) {
                    ForEach(layout.categories, id: \.self) { category in
                        Text(category.title).tag(category)
                    }
                }
            } header: {
                Text("分类")
            } footer: {
                Text("可拖动排序或隐藏分类。")
            }
            Section("键盘") {
                Picker("草稿插入格式", selection: Binding(get: { layout.preferredOutput ?? .plain }, set: { layout.preferredOutput = $0 })) {
                    ForEach(FormulaOutput.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("默认符号格式", selection: Binding(get: { layout.preferredSymbols ?? .latex }, set: { layout.preferredSymbols = $0 })) {
                    Text("LaTeX").tag(SymbolOutput.latex)
                    Text("Unicode").tag(SymbolOutput.unicode)
                }
                Toggle("按键振动", isOn: $layout.hapticsEnabled)
                Toggle("按键音", isOn: $layout.keyClicksEnabled)
                Toggle("显示符号行", isOn: $layout.showsSymbolRow)
                Toggle("显示导航行", isOn: $layout.showsNavigationRow)
            }
        }
        .appSettingsChrome()
        .navigationTitle("数学键盘")
        .toolbar { EditButton() }
        .sheet(isPresented: $adding) {
            ShortcutPicker { shortcut in
                guard layout.shortcuts.count < 6, !layout.shortcuts.contains(shortcut) else { return }
                layout.shortcuts.append(shortcut)
            }
        }
        .onChange(of: layout) { store.save(layout) }
    }

    private var hiddenCategories: [KeyboardCategory] {
        KeyboardCategory.allCases.filter { !layout.categories.contains($0) }
    }

    private func remove(_ category: KeyboardCategory) {
        guard layout.categories.count > 1 else { return }
        layout.categories.removeAll { $0 == category }
        if layout.defaultCategory == category, let first = layout.categories.first {
            layout.defaultCategory = first
        }
    }
}

private struct ShortcutPicker: View {
    let onSelect: (MathKeyboardShortcut) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var custom = ""
    private let symbols = ["x", "y", "t", "a", "b", "c", "1", "2", "3", "+", "-", "=", "<", ">", "×", "/", "π", "√"]

    var body: some View {
        NavigationStack {
            List {
                Section("常用符号") {
                    ForEach(symbolRows.indices, id: \.self) { index in
                        symbolRow(symbolRows[index])
                    }
                }
                Section("模板") {
                    ForEach(FormulaTemplate.allCases) { template in
                        Button {
                            onSelect(.template(template))
                            dismiss()
                        } label: {
                            HStack {
                                Text(template.label).font(.system(.body, design: .serif))
                                Spacer()
                                Text(template.name).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("自定义") {
                    HStack {
                        TextField("输入常用键内容", text: $custom)
                        Button("添加") {
                            let value = custom.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !value.isEmpty else { return }
                            onSelect(.text(value))
                            dismiss()
                        }
                        .disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .appSettingsChrome()
            .navigationTitle("添加常用键")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private var symbolRows: [[String]] {
        stride(from: 0, to: symbols.count, by: 6).map { start in
            Array(symbols[start..<min(start + 6, symbols.count)])
        }
    }

    private func symbolRow(_ values: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.self) { value in
                symbolButton(value)
            }
        }
    }

    private func symbolButton(_ value: String) -> some View {
        Button(value) {
            onSelect(.text(value))
            dismiss()
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
    }
}
