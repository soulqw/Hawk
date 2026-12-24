import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 设置二级面板：生命周期 Hook 的配置入口。
///
/// 复刻 Trae 的 Hooks 面板：作用域切换（全局 / 项目）+ 已配置 Hooks 开关 +
/// 执行模式（沙箱）+ 查看日志。列表展示的是「内置 + 全局 + 项目」合并后的最终结果，
/// 让三层配置的合并结果直接可见。
struct HooksView: View {
    @Bindable var vm: AppViewModel
    /// 独立弹出时的返回回调；内嵌进设置左分类栏时为 nil。
    var onClose: (() -> Void)? = nil

    @State private var scope: HookScope = .global
    @State private var isEditing = false
    @State private var draft = HookDraft()
    @State private var showingLogs = false
    @State private var showingConfigEditor = false
    @State private var configText = ""
    @State private var errorMessage: String?

    private var projectAvailable: Bool {
        !vm.workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                introSection
                hooksSection
                if isEditing { editorSection }
                actionsSection
                executionSection
            }
            .formStyle(.grouped)
        }
        .sheet(isPresented: $showingLogs) {
            HookLogsView(vm: vm, onClose: { showingLogs = false })
                .frame(minWidth: 720, minHeight: 520)
        }
        .sheet(isPresented: $showingConfigEditor) {
            HookConfigEditorSheet(
                scopeTitle: scope.title,
                path: vm.hookStore.path(for: scope),
                text: $configText,
                onCancel: { showingConfigEditor = false },
                onConfirm: {
                    do {
                        try vm.replaceHookConfig(with: configText, scope: scope)
                        errorMessage = nil
                    } catch {
                        errorMessage = "保存配置失败：\(error.localizedDescription)"
                    }
                    showingConfigEditor = false
                }
            )
            .frame(minWidth: 660, minHeight: 560)
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            if let onClose {
                Button(action: { if isEditing { cancelEditing() } else { onClose() } }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("返回设置")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Hooks")
                    .font(.system(size: 13, weight: .semibold))
                Text("在任务完成 / 失败等固定节点自动执行本地命令")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Picker("", selection: $scope) {
                ForEach(HookScope.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - 说明

    private var introSection: some View {
        Section("Hooks") {
            Text("列表是「内置 + 全局 + 项目」三层配置合并后的最终结果：同一 ID 以你的定义为准（用户优先），内置实现不可编辑，只能开关。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - 已生效的 Hooks

    private var hooksSection: some View {
        Section("已生效的 Hooks") {
            if vm.resolvedHooks.isEmpty {
                Text("当前没有任何 Hook。可在下方新增。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(HookEvent.allCases) { event in
                    let items = vm.resolvedHooks.filter { $0.event == event }
                    if !items.isEmpty {
                        eventGroup(event: event, items: items)
                    }
                }
            }
        }
    }

    private func eventGroup(event: HookEvent, items: [ResolvedHook]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(event.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items) { hook in
                HookRow(
                    hook: hook,
                    canEdit: isEditable(hook),
                    onToggle: { toggle(hook, enabled: $0) },
                    onEdit: { startEditing(hook) },
                    onDelete: { delete(hook) }
                )
            }
        }
        .padding(.vertical, 2)
    }

    /// 只有「定义在当前选中作用域」的 Hook 才能在这里编辑。
    private func isEditable(_ hook: ResolvedHook) -> Bool {
        guard hook.isEditable else { return false }
        if scope == .project && !projectAvailable { return false }
        return hook.origin.rawValue == scope.rawValue
    }

    // MARK: - 编辑

    private var editorSection: some View {
        Section(draft.originalID == nil ? "新增 Hook（\(scope.title)）" : "编辑 Hook（\(scope.title)）") {
            Picker("触发事件", selection: $draft.event) {
                ForEach(HookEvent.allCases) { item in
                    Text(item.title).tag(item)
                }
            }

            TextField("Hook ID", text: $draft.id, prompt: Text("例如 my.team.notify"))
                .font(.system(size: 12, design: .monospaced))
                .disabled(draft.originalID != nil)
            Text("ID 是合并与开关的唯一键；同 ID 会覆盖内置或上一层的定义。")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            TextField("说明", text: $draft.description, prompt: Text("这条 Hook 用来做什么"))

            TextField("命令", text: $draft.command, prompt: Text("/usr/bin/osascript -e '...'"))
                .font(.system(size: 12, design: .monospaced))
            Text("命令交给 /bin/sh -c 执行；事件负载从 stdin 以 JSON 传入，也可读 HAWK_EVENT、HAWK_SUMMARY 等环境变量。")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            TextField("超时（秒，可选）", text: $draft.timeout, prompt: Text("默认 10"))
                .font(.system(size: 12, design: .monospaced))

            HStack {
                Button("保存") { save() }
                    .disabled(!draft.isValid)
                Button("取消") { cancelEditing() }
            }
        }
    }

    // MARK: - 作用域操作

    private var actionsSection: some View {
        Section("当前作用域：\(scope.title)") {
            if scope == .project && !projectAvailable {
                Text("尚未选择工作区，项目级 Hook 无处落盘。请先在「工作区」中选好目录。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                HStack {
                    Button {
                        startNew()
                    } label: {
                        Label("新增 Hook", systemImage: "plus")
                    }
                    Button {
                        importConfig()
                    } label: {
                        Label("导入配置…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        vm.revealHooksFile(for: scope)
                    } label: {
                        Label("显示配置文件", systemImage: "folder")
                    }
                    Button {
                        configText = vm.hookConfigText(for: scope)
                        showingConfigEditor = true
                    } label: {
                        Label("编辑配置文件", systemImage: "square.and.pencil")
                    }
                }
                Text(vm.hookStore.path(for: scope))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
        }
    }

    // MARK: - 执行模式

    private var executionSection: some View {
        Section("执行") {
            Toggle("在沙箱中运行", isOn: $vm.hooksRunInSandbox)
            Text("开启后 Hook 命令禁止写文件（临时目录除外），适合运行不完全信任的脚本。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                showingLogs = true
            } label: {
                Label("查看执行日志", systemImage: "list.bullet.rectangle")
            }
        }
    }

    // MARK: - 动作

    private func startNew() {
        draft = HookDraft()
        draft.event = .taskCompleted
        errorMessage = nil
        isEditing = true
    }

    private func startEditing(_ hook: ResolvedHook) {
        draft = HookDraft(from: hook)
        errorMessage = nil
        isEditing = true
    }

    private func cancelEditing() {
        isEditing = false
        errorMessage = nil
    }

    private func save() {
        do {
            try vm.upsertHook(draft.definition, event: draft.event, scope: scope, replacing: draft.originalID)
            cancelEditing()
        } catch {
            errorMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func toggle(_ hook: ResolvedHook, enabled: Bool) {
        do {
            try vm.setHookEnabled(hook, enabled: enabled, scope: scope)
            errorMessage = nil
        } catch {
            errorMessage = "更新开关失败：\(error.localizedDescription)"
        }
    }

    private func delete(_ hook: ResolvedHook) {
        do {
            try vm.deleteHook(hook, scope: scope)
            errorMessage = nil
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.prompt = "导入"
        panel.message = "选择 hooks 配置文件，将按 ID 合并进「\(scope.title)」作用域"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try vm.importHooks(from: url, scope: scope)
            errorMessage = nil
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 单条 Hook 行

private struct HookRow: View {
    let hook: ResolvedHook
    let canEdit: Bool
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(hook.definition.displayName)
                        .font(.system(size: 12, weight: .medium))
                    badge(hook.origin.title, tint: hook.origin == .builtin ? .secondary : .accentColor)
                }
                Text(hook.definition.displayCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if canEdit {
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .help("编辑")
                Button(action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("删除")
            } else if hook.origin == .builtin {
                Image(systemName: "lock")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .help("内置 Hook 的实现不可编辑，只能开关")
            }

            Toggle("", isOn: Binding(get: { hook.isEnabled }, set: onToggle))
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.vertical, 2)
        .opacity(hook.isEnabled ? 1 : 0.55)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(tint.opacity(0.15)))
            .foregroundStyle(tint)
    }
}

// MARK: - 编辑草稿

private struct HookDraft {
    var originalID: String?
    var event: HookEvent = .taskCompleted
    var id: String = ""
    var description: String = ""
    var command: String = ""
    var timeout: String = ""

    init() {}

    init(from hook: ResolvedHook) {
        originalID = hook.id
        event = hook.event
        id = hook.id
        description = hook.definition.description ?? ""
        command = hook.definition.command
        timeout = hook.definition.timeout.map { String($0) } ?? ""
    }

    var definition: HookDefinition {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return HookDefinition(
            id: trimmedID,
            description: trimmedDescription.isEmpty ? nil : trimmedDescription,
            command: command.trimmingCharacters(in: .whitespacesAndNewlines),
            timeout: Double(timeout.trimmingCharacters(in: .whitespaces))
        )
    }

    var isValid: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - 执行日志

private struct HookLogsView: View {
    @Bindable var vm: AppViewModel
    let onClose: () -> Void

    var body: some View {
        ModalSheet(title: "Hook 执行日志", onClose: onClose) {
            VStack(spacing: 0) {
                HStack {
                    Text("最近 \(vm.hookLogs.count) 条记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清空") { vm.clearHookLogs() }
                        .disabled(vm.hookLogs.isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                Divider()

                if vm.hookLogs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("还没有执行记录")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(vm.hookLogs.reversed()) { record in
                                HookLogRow(record: record)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

private struct HookLogRow: View {
    let record: HookExecutionRecord

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: record.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(record.succeeded ? Color.green : Color.orange)
                Text(record.hookID)
                    .font(.system(size: 12, weight: .semibold))
                Text(record.event)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                Spacer()
                Text(Self.timeFormatter.string(from: record.startedAt))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.2fs", record.duration))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Text("来源 \(record.origin)")
                Text("·")
                Text(record.exitCode.map { "退出码 \($0)" } ?? "未启动")
                if record.timedOut {
                    Text("·")
                    Text("已超时").foregroundStyle(.orange)
                }
                if record.sandboxed {
                    Text("·")
                    Text("沙箱")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            Text(record.command)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            if !record.output.isEmpty {
                Text(record.output)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }
}

// MARK: - 编辑配置文件

/// 「编辑配置文件」：直接编辑某作用域的 hooks.json 原文。
///
/// 边输入边校验 JSON 与结构合法性，合法才允许确认；确认后整份覆盖该文件并刷新面板。
/// 兜底：清空整个编辑面板也视为合法，确认即清空该作用域的全部自定义 Hook。
private struct HookConfigEditorSheet: View {
    let scopeTitle: String
    let path: String
    @Binding var text: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isClearing: Bool { trimmed.isEmpty }
    private var validationError: String? { HookStore.validateConfigText(text) }

    var body: some View {
        ModalSheet(title: "编辑配置文件（\(scopeTitle)）", onClose: onCancel) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                    Text(path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                Divider()

                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                HStack(spacing: 8) {
                    statusView
                    Spacer(minLength: 8)
                    Button("取消", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("确认", action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(validationError != nil)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        if let validationError {
            Label(validationError, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if isClearing {
            Label("内容为空：确认后将清空该作用域的全部自定义 Hook", systemImage: "trash")
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            Label("JSON 格式正确", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}
