import AppKit
import SwiftUI

/// 设置 → 规则：Trae 式左列表 + 右编辑器。
///
/// 左侧按「全局规则 / 项目规则」分区列出，右侧可预览正文、编辑描述与正文、保存与删除。
/// 规则是常驻的硬性约束，每轮注入，优先级高于记忆与技能。
struct RulesView: View {
    @Bindable var vm: AppViewModel

    @State private var selection: String?
    @State private var draftDescription = ""
    @State private var draftBody = ""
    /// 是否处于编辑模式：默认只读预览，进入编辑后才可改内容并出现保存 / 撤销按钮。
    @State private var isEditing = false
    @State private var showNewSheet = false
    @State private var pendingDelete: RuleFile?

    private var selectedFile: RuleFile? {
        vm.ruleCandidates.first { $0.id == selection }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 240)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear(perform: ensureSelection)
        .onChange(of: vm.ruleCandidates) { _, _ in ensureSelection() }
        .onChange(of: selection) { _, _ in
            isEditing = false
            loadDraft()
        }
        .sheet(isPresented: $showNewSheet) {
            NewRuleSheet(vm: vm) { created in
                selection = created.id
                showNewSheet = false
            }
            .frame(minWidth: 470, minHeight: 560)
        }
        .alert("删除这条规则？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let file = pendingDelete {
                    vm.deleteRule(file)
                    selection = nil
                }
                pendingDelete = nil
            }
        } message: {
            Text(pendingDelete.map { "将删除文件：\($0.path)\n此操作不可撤销。" } ?? "")
        }
    }

    // MARK: - 左列表

    private var sidebar: some View {
        List(selection: $selection) {
            Section("全局规则") {
                row(vm.globalRuleFile).tag(vm.globalRuleFile.id)
            }

            Section(projectSectionTitle) {
                if vm.projectRuleFiles.isEmpty {
                    Text(vm.projectRulesDir.isEmpty ? "先选择工作区" : "还没有项目规则")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.projectRuleFiles) { file in
                        row(file).tag(file.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button {
                showNewSheet = true
            } label: {
                Label("新建规则", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .padding(10)
            .background(.bar)
        }
    }

    private var projectSectionTitle: String {
        vm.projectName.isEmpty ? "项目规则" : "项目规则 · \(vm.projectName)"
    }

    private func row(_ file: RuleFile) -> some View {
        let exists = FileManager.default.fileExists(atPath: file.path)
        let meta = vm.ruleMeta(for: file)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(file.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if !exists {
                    Text("未创建")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if !meta.description.isEmpty {
                Text(meta.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if exists {
                Text("无描述")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 右详情

    @ViewBuilder
    private var detail: some View {
        if let file = selectedFile {
            editor(for: file)
        } else {
            ContentUnavailableView(
                "未选择规则",
                systemImage: "checklist",
                description: Text("在左侧选择一条规则，或点左下角「新建规则」。")
            )
        }
    }

    private func editor(for file: RuleFile) -> some View {
        let exists = FileManager.default.fileExists(atPath: file.path)
        let enabled = vm.loadedRuleFiles.contains(file)

        return VStack(spacing: 0) {
            header(file, exists: exists, enabled: enabled)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    descriptionBlock
                    bodyBlock

                    HStack(spacing: 8) {
                        if isEditing {
                            Button {
                                vm.saveRule(file, description: draftDescription, body: draftBody)
                                isEditing = false
                                loadDraft()
                            } label: {
                                Label("保存", systemImage: "checkmark")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!hasChanges)

                            Button("撤销修改") { loadDraft() }
                                .disabled(!hasChanges)

                            Button("取消") {
                                loadDraft()
                                isEditing = false
                            }
                        } else {
                            Button {
                                isEditing = true
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Spacer(minLength: 8)

                        // 全局规则为内置的唯一文件，不可删除；仅自建的项目规则可删。
                        if !file.isGlobal {
                            Button(role: .destructive) {
                                pendingDelete = file
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            .disabled(!exists)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func header(_ file: RuleFile, exists: Bool, enabled: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.title)
                        .font(.title3.weight(.semibold))
                    Text(file.scope)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        .foregroundStyle(.secondary)
                    if !exists {
                        Text("未创建")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(file.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Toggle("生效", isOn: Binding(
                get: { enabled },
                set: { vm.setRuleEnabled(file, enabled: $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(!exists)
            .help("停用的规则不参与装载")

            Button {
                vm.revealRule(file)
            } label: {
                Image(systemName: "folder")
            }
            .disabled(!exists)
            .help("在 Finder 中定位")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.bar)
    }

    @ViewBuilder
    private var descriptionBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("描述")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if isEditing {
                TextField("一句话说明这条规则的作用", text: $draftDescription)
                    .textFieldStyle(.roundedBorder)
            } else {
                Text(draftDescription.isEmpty ? "（无描述）" : draftDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(draftDescription.isEmpty ? .tertiary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text("描述只用于界面展示，不会注入给模型。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var bodyBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("正文")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(draftBody.count) 字符")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                if isEditing {
                    Text("编辑模式")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("只读预览")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            if isEditing {
                TextEditor(text: $draftBody)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 280)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            } else {
                Text(draftBody.isEmpty ? "（正文为空）" : draftBody)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            }
        }
    }

    // MARK: - 状态

    private var hasChanges: Bool {
        guard let file = selectedFile else { return false }
        let meta = vm.ruleMeta(for: file)
        return draftDescription != meta.description || draftBody != meta.body
    }

    private func ensureSelection() {
        if selection == nil || !vm.ruleCandidates.contains(where: { $0.id == selection }) {
            selection = vm.ruleCandidates.first?.id
            loadDraft()
        }
    }

    private func loadDraft() {
        guard let file = selectedFile else {
            draftDescription = ""
            draftBody = ""
            return
        }
        let meta = vm.ruleMeta(for: file)
        draftDescription = meta.description
        draftBody = meta.body
    }
}

// MARK: - 新建规则

/// 新建规则弹窗：选择作用域，填名称 / 描述 / 正文。
private struct NewRuleSheet: View {
    @Bindable var vm: AppViewModel
    let onCreated: (RuleFile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scope: RuleScope = .project
    @State private var name = ""
    @State private var description = ""
    @State private var draftBody = AppViewModel.ruleBodyTemplate

    private var projectAvailable: Bool { !vm.projectRulesDir.isEmpty }

    private var globalExists: Bool {
        FileManager.default.fileExists(atPath: vm.globalRulesPath)
    }

    private var canCreate: Bool {
        scope == .global || (projectAvailable && !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("新建规则")
                    .font(.headline)
                Spacer()
                Button("取消") { dismiss() }
            }
            .padding(16)
            Divider()

            Form {
                Picker("作用域", selection: $scope) {
                    Text("全局规则").tag(RuleScope.global)
                    Text("项目规则").tag(RuleScope.project)
                }
                .pickerStyle(.segmented)

                if scope == .project {
                    if projectAvailable {
                        TextField("规则名称", text: $name, prompt: Text("如 swift-style"))
                        Text("将写入：\(vm.projectRulesDir)/…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("请先在设置里选择工作区，才能新建项目规则。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else if globalExists {
                    Text("全局规则文件已存在，创建将覆盖原内容。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                TextField("描述", text: $description, prompt: Text("一句话说明这条规则的作用"))

                VStack(alignment: .leading, spacing: 4) {
                    Text("正文")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $draftBody)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 180)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    if let created = vm.createRule(scope: scope, name: name, description: description, body: draftBody) {
                        onCreated(created)
                    } else {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canCreate)
            }
            .padding(16)
        }
    }
}

// MARK: - 上下文面板内嵌的规则区块

/// 规则装载区块：按「全局 / 项目」分区列出，支持逐条启停、描述展示、正文预览与在 Finder 中定位。
///
/// 用于「上下文管理」面板内联展示；设置里的完整编辑器见 `RulesView`。
struct RulesSection: View {
    @Bindable var vm: AppViewModel
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("规则", systemImage: "checklist")
                    .font(.callout.weight(.medium))
                Spacer()
                Text(vm.loadedRuleFiles.isEmpty ? "未装载" : "\(vm.loadedRuleFiles.count)/\(vm.ruleCandidates.count) 生效")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button("打开全局规则") { vm.openGlobalRules() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Text("规则是常驻的硬性约束，每轮都注入，优先级高于记忆与技能。全局位置：\(vm.globalRulesPath)")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)

            group(title: "全局规则", files: [vm.globalRuleFile])
            if !vm.projectRuleFiles.isEmpty {
                group(title: "项目规则 · \(vm.projectName)", files: vm.projectRuleFiles)
            }
        }
    }

    private func group(title: String, files: [RuleFile]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(files) { row($0) }
        }
    }

    private func row(_ file: RuleFile) -> some View {
        let exists = FileManager.default.fileExists(atPath: file.path)
        let enabled = vm.loadedRuleFiles.contains(file)
        let meta = vm.ruleMeta(for: file)
        let isExpanded = expanded.contains(file.id)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { enabled },
                    set: { vm.setRuleEnabled(file, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(!exists)
                .help(exists ? (enabled ? "停用这条规则" : "启用这条规则") : "规则文件尚未创建")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(file.title)
                            .font(.system(size: 11, weight: .medium))
                        if !exists {
                            Text("未创建")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if !meta.description.isEmpty {
                        Text(meta.description)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(file.path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 0)

                if exists && !meta.body.isEmpty {
                    Button {
                        if isExpanded { expanded.remove(file.id) } else { expanded.insert(file.id) }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("预览正文")
                }

                Button {
                    vm.revealRule(file)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(!exists)
                .help("在 Finder 中定位")
            }

            if isExpanded {
                Text(meta.body)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            }
        }
    }
}
