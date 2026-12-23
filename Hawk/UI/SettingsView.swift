import AppKit
import SwiftUI
import UserNotifications

/// 右侧检视器：所有可调参数集中在这里。
struct SettingsView: View {
    @Bindable var vm: AppViewModel
    @State private var showHooks = false
    @State private var showMCP = false
    @State private var showSkills = false
    @State private var showGeneral = false
    @State private var showNotification = false
    @State private var showAutoRun = false
    /// 二级「自动放行」面板：命令清单是否处于编辑模式。
    @State private var autoRunEditing = false
    @State private var autoRunResetConfirm = false

    var body: some View {
        Group {
            if showHooks {
                HooksView(vm: vm, onClose: { showHooks = false })
            } else if showMCP {
                MCPView(vm: vm, onClose: { showMCP = false })
            } else if showSkills {
                SkillsView(vm: vm, onClose: { showSkills = false })
            } else if showNotification {
                notificationPanel
            } else if showAutoRun {
                autoRunPanel
            } else if showGeneral {
                generalPanel
            } else {
                rootForm
            }
        }
        .navigationTitle(navigationTitle)
    }

    private var navigationTitle: String {
        if showHooks { return "Hooks" }
        if showMCP { return "MCP" }
        if showSkills { return "Skill" }
        if showNotification { return "通知" }
        if showAutoRun { return "自动放行" }
        if showGeneral { return "模型与运行" }
        return "设置"
    }

    // MARK: - 设置首层（二级入口）

    /// 设置首层：只列入口，点进去才是具体配置。
    private var rootForm: some View {
        Form {
            Section {
                entryRow(
                    title: "通知",
                    subtitle: "查看系统通知权限，并控制是否发送通知",
                    systemImage: "bell.badge"
                ) { showNotification = true }

                entryRow(
                    title: "模型与运行",
                    subtitle: "推理服务、我的模型、运行参数、工作区与安全",
                    systemImage: "slider.horizontal.3"
                ) { showGeneral = true }

                entryRow(
                    title: "Skill",
                    subtitle: "查看已加载的 Skill 及其目录",
                    systemImage: "sparkles.rectangle.stack"
                ) { showSkills = true }

                entryRow(
                    title: "Hooks",
                    subtitle: "在任务完成 / 失败等节点自动执行命令",
                    systemImage: "bolt.circle"
                ) { showHooks = true }

                entryRow(
                    title: "MCP",
                    subtitle: "接入本地 MCP server，把外部工具提供给模型",
                    systemImage: "puzzlepiece.extension"
                ) { showMCP = true }
            }
        }
        .formStyle(.grouped)
    }

    /// 一行入口：图标 + 标题 + 说明 + 右侧箭头。
    private func entryRow(
        title: String,
        subtitle: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 三级：模型与运行

    private var generalPanel: some View {
        VStack(spacing: 0) {
            panelHeader(title: "模型与运行", systemImage: "slider.horizontal.3") { showGeneral = false }
            Divider()
            Form {
                serviceSection
                modelsSection
                runSection
                workspaceSection
                commandPolicySection
                safetySection
            }
            .formStyle(.grouped)
        }
    }

    /// 三级面板顶栏：返回设置 + 标题。
    private func panelHeader(title: String, systemImage: String, onBack: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("返回设置")

            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - 三级：通知

    private var notificationPanel: some View {
        VStack(spacing: 0) {
            panelHeader(title: "通知", systemImage: "bell.badge") { showNotification = false }
            Divider()
            NotificationSettingsPanel(vm: vm)
        }
    }

    // MARK: - 推理服务

    private var serviceSection: some View {
        Section("推理服务") {
            Picker("预设", selection: $vm.providerID) {
                ForEach(ProviderPreset.all) { preset in
                    Text(preset.name).tag(preset.id)
                }
            }
            .onChange(of: vm.providerID) { _, newValue in
                // 切换预设：地址与模型跟随联动；云端服务未连接时弹出 Connect 弹窗。
                vm.applyProviderPreset(newValue)
            }

            TextField("服务地址", text: $vm.baseURL, prompt: Text(ProviderPreset.preset(for: vm.providerID).baseURL))
                .font(.system(size: 12, design: .monospaced))
            Text("留空则使用预设地址。必须兼容 OpenAI 的 /v1/chat/completions。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(
                    "API Key",
                    text: $vm.apiKey,
                    prompt: Text(ProviderPreset.preset(for: vm.providerID).apiKey.isEmpty
                                 ? "粘贴你的 API Key"
                                 : ProviderPreset.preset(for: vm.providerID).apiKey)
                )
                .font(.system(size: 12, design: .monospaced))

                if vm.providerAPIKeys[vm.providerID] != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .help("已连接")
                }
            }
            Text(apiKeyHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField(
                    "模型",
                    text: $vm.model,
                    prompt: Text(ProviderPreset.preset(for: vm.providerID).defaultModel.isEmpty
                                 ? "模型名"
                                 : ProviderPreset.preset(for: vm.providerID).defaultModel)
                )
                    .font(.system(size: 12, design: .monospaced))
                Menu {
                    if vm.availableModels.isEmpty {
                        Text("点「刷新」获取模型列表")
                    } else {
                        ForEach(vm.availableModels) { item in
                            Button(modelMenuLabel(item)) { vm.model = item.id }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    vm.refreshModels()
                } label: {
                    if vm.isRefreshingModels {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(vm.isRefreshingModels)
            }

            if let remote = currentModelRemote {
                Text("当前：\(modelMenuLabel(remote))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(vm.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 我的模型

    private var modelsSection: some View {
        Section("我的模型") {
            if vm.favoriteModels.isEmpty {
                Text("还没有收藏模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(vm.favoriteModels) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(ProviderPreset.preset(for: item.providerID).name) · \(item.model)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if let badge = item.badge {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                        Spacer(minLength: 6)
                        Button {
                            vm.removeFavorite(item)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("从我的模型移除")
                    }
                }
            }

            Button {
                vm.addCurrentModelToFavorites()
            } label: {
                Label("把当前模型加入我的模型", systemImage: "star")
            }
            .disabled(vm.isCurrentModelFavorite)
            Text(vm.isCurrentModelFavorite
                 ? "当前模型已在「我的模型」中。"
                 : "收藏后可跨服务快速切换；该清单仅保存在本地。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 当前模型在在线列表中的完整条目（含展示名与版本号），未拉取到时为 nil。
    private var currentModelRemote: RemoteModel? {
        vm.availableModels.first { $0.id == vm.resolvedModel }
    }

    /// 菜单/说明里的模型展示串：有版本号时一并带上。
    private func modelMenuLabel(_ item: RemoteModel) -> String {
        guard let badge = item.badge else { return item.title }
        return "\(item.title)（\(badge)）"
    }

    private var apiKeyHint: String {
        let preset = ProviderPreset.preset(for: vm.providerID)
        // 本地服务：预设自带占位 Key，无需真实填写。
        guard preset.apiKey.isEmpty else {
            return "本地服务一般可留空或任意值。"
        }
        let connected = vm.providerAPIKeys[preset.id] != nil
        if connected {
            return "已连接 \(preset.name)，可在此修改 API Key。"
        }
        return "尚未连接 \(preset.name)。切换预设时会弹出连接窗口，也可直接在此粘贴 API Key。"
    }

    // MARK: - 运行参数

    private var runSection: some View {
        Section("运行参数") {
            Picker("工具调用方言", selection: $vm.dialect) {
                ForEach(ToolDialect.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            Text(vm.dialect.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            Stepper(value: $vm.maxSteps, in: 1...100) {
                Text("最大步数：\(vm.maxSteps)")
            }
            Text("模型连续调用工具的轮数上限，防止死循环。")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading) {
                HStack {
                    Text("温度")
                    Spacer()
                    Text(String(format: "%.1f", vm.temperature))
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12, design: .monospaced))
                }
                Slider(value: $vm.temperature, in: 0...1.5, step: 0.1)
            }

            Stepper(value: $vm.timeout, in: 30...1800, step: 30) {
                Text("请求超时：\(Int(vm.timeout)) 秒")
            }
        }
    }

    // MARK: - 工作区

    private var workspaceSection: some View {
        Section("工作区") {
            if vm.workspacePath.isEmpty {
                Text("尚未选择")
                    .foregroundStyle(.secondary)
            } else {
                Text(vm.workspacePath)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }
            Button {
                vm.chooseWorkspace()
            } label: {
                Label("选择文件夹…", systemImage: "folder")
            }
            Text("Agent 的全部读写都被限制在这个目录内，越界会被拒绝。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 自动放行策略

    /// 主面板里的「自动放行模式」：标题右侧总开关 + 生效命令只读预览 + 进入二级菜单。
    private var commandPolicySection: some View {
        Section {
            autoRunPreview

            entryRow(
                title: "编辑与规则",
                subtitle: "编辑自动放行命令 · 常用豁免规则",
                systemImage: "checklist"
            ) { showAutoRun = true }
        } header: {
            HStack(spacing: 8) {
                Text("自动放行模式")
                Spacer(minLength: 8)
                Toggle("", isOn: $vm.autoRunEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
    }

    /// 生效命令的只读预览：把当前实际放行的命令拼成一段可滚动文本。
    private var autoRunPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(vm.autoRunEnabled
                 ? "已生效的命令（\(vm.effectiveAutoRunCommands.count) 条，只读预览）"
                 : "已关闭：所有命令都会在执行前弹框确认")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                Text(vm.effectiveAutoRunCommands.joined(separator: "  "))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 88)
        }
    }

    /// 二级「自动放行」面板：编辑自动放行命令 + 内置常用豁免规则。
    private var autoRunPanel: some View {
        VStack(spacing: 0) {
            panelHeader(title: "自动放行", systemImage: "checklist") {
                autoRunEditing = false
                showAutoRun = false
            }
            Divider()
            Form {
                Section {
                    if autoRunEditing {
                        TextEditor(text: $vm.autoRunRulesText)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(height: 150)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))

                        HStack(spacing: 8) {
                            Button("恢复默认规则") { autoRunResetConfirm = true }
                            Spacer(minLength: 8)
                            Button("完成") { autoRunEditing = false }
                        }
                        .controlSize(.small)
                    } else {
                        Text("当前生效 \(vm.effectiveAutoRunCommands.count) 条命令（每行一条）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(vm.effectiveAutoRunCommands.joined(separator: "  "))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)

                        Button("编辑") {
                            vm.seedAutoRunRulesIfEmpty()
                            autoRunEditing = true
                        }
                        .controlSize(.small)
                    }
                } header: {
                    Text("自动放行命令")
                } footer: {
                    Text("命中清单的命令直接执行；未命中的会在执行前弹框确认。「总是允许」会把该命令加入这份清单。高敏感命令（如 rm、git push）默认不在清单里。")
                }

                Section("常用豁免规则（内置，只读）") {
                    let library = SafetyGuard.builtinRuleLibrary

                    DisclosureGroup("低敏感 · 默认自动放行（\(library.low.count) 条）") {
                        builtinRuleList(library.low)
                    }
                    DisclosureGroup("高敏感 · 默认需确认（\(library.high.count) 条）") {
                        builtinRuleList(library.high)
                    }
                }
            }
            .formStyle(.grouped)
            .alert("恢复默认规则？", isPresented: $autoRunResetConfirm) {
                Button("取消", role: .cancel) {}
                Button("恢复默认", role: .destructive) { vm.resetAutoRunRules() }
            } message: {
                Text("将丢弃你当前的自定义清单，恢复为内置默认规则，此操作不可撤销。")
            }
        }
    }

    private func builtinRuleList(_ rules: [String]) -> some View {
        Text(rules.joined(separator: "  "))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 2)
    }

    // MARK: - 安全

    private var safetySection: some View {
        Section("安全") {
            Toggle("允许写入文件", isOn: $vm.allowWrite)
            Text("关闭写入即进入只读模式；开启写入后，改文件与跑命令会直接执行。")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("追加的危险命令正则（每行一条）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $vm.extraDangerousText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 64)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                Text("命中即直接拒绝，且不提供一次放行。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Button("恢复默认设置") { vm.resetToDefaults() }
        }
    }
}

// MARK: - 通知设置

/// 「通知」三级面板：上方展示系统授权状态并可按需申请，下方是 Hawk 自身的手动总开关。
private struct NotificationSettingsPanel: View {
    @Bindable var vm: AppViewModel
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var isRequesting = false

    var body: some View {
        Form {
            Section("系统权限") {
                HStack(spacing: 8) {
                    Image(systemName: statusSymbol)
                        .foregroundStyle(statusColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle)
                        Text(statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }

                if status == .notDetermined {
                    Button {
                        requestPermission()
                    } label: {
                        Label("申请通知权限", systemImage: "bell.badge")
                    }
                    .disabled(isRequesting)
                }

                if status == .denied {
                    Button {
                        requestPermission()
                    } label: {
                        Label("重新申请通知权限", systemImage: "bell.badge")
                    }
                    .disabled(isRequesting)

                    Button {
                        openSystemNotificationSettings()
                    } label: {
                        Label("打开系统通知设置", systemImage: "gearshape")
                    }
                }
            }

            Section("Hawk 通知") {
                Toggle("允许发送通知", isOn: $vm.notificationsEnabled)
                Text("关闭后 Hawk 自身不再发送任何通知，与系统授权无关。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await refreshStatus() }
    }

    // MARK: 状态展示

    private var statusTitle: String {
        switch status {
        case .authorized, .provisional: return "已授予"
        case .denied: return "已被拒绝"
        case .notDetermined: return "未授予"
        @unknown default: return "未知"
        }
    }

    private var statusDetail: String {
        switch status {
        case .authorized, .provisional: return "系统允许 Hawk 发送通知。"
        case .denied: return "请在 系统设置 → 通知 → Hawk 中手动允许。"
        case .notDetermined: return "点下方按钮申请系统通知权限。"
        @unknown default: return "无法获取系统通知授权状态。"
        }
    }

    private var statusSymbol: String {
        switch status {
        case .authorized, .provisional: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .notDetermined: return "questionmark.circle.fill"
        @unknown default: return "questionmark.circle.fill"
        }
    }

    private var statusColor: Color {
        switch status {
        case .authorized, .provisional: return .green
        case .denied: return .red
        case .notDetermined: return .orange
        @unknown default: return .secondary
        }
    }

    // MARK: 动作

    private func refreshStatus() async {
        status = await Notifier.shared.currentStatus()
    }

    /// 申请系统通知权限：系统授予后把 Hawk 的手动开关也一并打开。
    private func requestPermission() {
        isRequesting = true
        Task {
            let granted = await Notifier.shared.requestAuthorization()
            await refreshStatus()
            if granted { vm.notificationsEnabled = true }
            isRequesting = false
        }
    }

    private func openSystemNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
