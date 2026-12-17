import SwiftUI

/// 右侧检视器：所有可调参数集中在这里。
struct SettingsView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        Form {
            serviceSection
            modelsSection
            runSection
            workspaceSection
            safetySection
        }
        .formStyle(.grouped)
        .navigationTitle("设置")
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

    // MARK: - 安全

    private var safetySection: some View {
        Section("安全") {
            Toggle("允许写入文件", isOn: $vm.allowWrite)
            Text("关闭写入即进入只读模式；开启写入后，改文件与跑命令会直接执行。")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("追加放行的命令（每行一条）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $vm.extraAllowedText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 64)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                Text("例如：gradlew、adb、./gradlew")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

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
            }

            Button("恢复默认设置") { vm.resetToDefaults() }
        }
    }
}
