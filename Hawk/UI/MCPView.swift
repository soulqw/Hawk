import SwiftUI

/// 设置二级面板：MCP server 的本地接入入口。
///
/// 复刻 Trae 的 MCP 面板：Local / Cloud 两个分页（当前仅实现 Local）+
/// server 列表（状态 badge / 开关 / 工具清单）+ 手动粘贴 JSON 配置添加。
struct MCPView: View {
    @Bindable var vm: AppViewModel
    /// 独立弹出时的返回回调；内嵌进设置左分类栏时为 nil。
    var onClose: (() -> Void)? = nil

    @State private var transport: MCPTransport = .local
    @State private var expanded: Set<String> = []
    @State private var showingManual = false
    @State private var manualText = ""
    @State private var manualError: String?
    @State private var showingConfigEditor = false
    @State private var configText = ""
    @State private var configSelection: TextSelection?
    @State private var errorMessage: String?

    private var manager: MCPManager { vm.mcpManager }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch transport {
            case .local:
                localBody
            case .cloud:
                cloudPlaceholder
            }
        }
        .sheet(isPresented: $showingManual) {
            MCPManualConfigSheet(
                text: $manualText,
                errorMessage: manualError,
                onCancel: { showingManual = false },
                onConfirm: confirmManual
            )
            .frame(minWidth: 640, minHeight: 520)
        }
        .sheet(isPresented: $showingConfigEditor) {
            MCPConfigEditorSheet(
                text: $configText,
                selection: $configSelection,
                onCancel: { showingConfigEditor = false },
                onConfirm: confirmConfigEditor
            )
            .frame(minWidth: 660, minHeight: 560)
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help("返回设置")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("MCP")
                    .font(.system(size: 13, weight: .semibold))
                Text("把外部工具通过 MCP 接进 Hawk（当前仅本地）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Picker("", selection: $transport) {
                ForEach(MCPTransport.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 160)

            Button {
                manualText = ""
                manualError = nil
                showingManual = true
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .fixedSize()

            Menu {
                Button {
                    configText = manager.configText()
                    configSelection = nil
                    showingConfigEditor = true
                } label: {
                    Label("编辑配置文件", systemImage: "square.and.pencil")
                }
                Button {
                    manager.revealConfigFile()
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("配置文件：\(MCPStore.globalPath)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Local

    private var localBody: some View {
        Form {
            Section {
                Text("本地 MCP server 是独立的可执行程序，Hawk 通过 stdio 与之通信。打开开关后会拉起进程并握手，状态变为 Ready 后，它的工具才可供模型调用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Server List") {
                if manager.servers.isEmpty {
                    emptyHint
                } else {
                    ForEach(manager.servers) { server in
                        MCPServerRow(
                            server: server,
                            state: manager.state(for: server.id),
                            isExpanded: expanded.contains(server.id),
                            onToggle: { manager.setEnabled($0, id: server.id) },
                            onRetry: { manager.retry(id: server.id) },
                            onDelete: { manager.remove(id: server.id) },
                            onEditConfig: { editServerConfig(server.id) },
                            onToggleExpand: { toggleExpanded(server.id) }
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "puzzlepiece.extension")
                    .foregroundStyle(.secondary)
                Text("还没有配置任何 MCP server")
                    .font(.system(size: 12, weight: .medium))
            }
            Text("点右上角 Add，粘贴一份 mcpServers JSON 即可。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Cloud

    private var cloudPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "cloud")
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)
            Text("Cloud MCP 暂未支持")
                .font(.system(size: 13, weight: .medium))
            Text("当前脚手架只实现本地 stdio server，云端（HTTP/SSE）接入留作后续扩展。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    // MARK: - 动作

    private func toggleExpanded(_ id: String) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }

    /// 打开配置文件编辑器，并把光标选中该 server 对应的 JSON 段。
    private func editServerConfig(_ id: String) {
        configText = manager.configText()
        if let range = MCPStore.range(ofServer: id, in: configText) {
            configSelection = TextSelection(range: range)
        } else {
            configSelection = nil
        }
        showingConfigEditor = true
    }

    private func confirmManual() {
        do {
            try manager.addServers(fromText: manualText)
            manualError = nil
            showingManual = false
        } catch {
            manualError = error.localizedDescription
        }
    }

    private func confirmConfigEditor() {
        do {
            try manager.replaceConfig(with: configText)
            errorMessage = nil
            showingConfigEditor = false
        } catch {
            errorMessage = "保存配置失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 单条 Server 行

private struct MCPServerRow: View {
    let server: MCPServerConfig
    let state: MCPServerState
    let isExpanded: Bool
    let onToggle: (Bool) -> Void
    let onRetry: () -> Void
    let onDelete: () -> Void
    let onEditConfig: () -> Void
    let onToggleExpand: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(server.displayName)
                            .font(.system(size: 12, weight: .medium))
                        stateBadge
                    }
                    Text(server.launchSummary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if case .error(let message) = state {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(3)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 8) {
                    if !state.tools.isEmpty {
                        Button(action: onToggleExpand) {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .help("查看工具")
                    }
                    Button(action: onEditConfig) {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .help("在配置文件里编辑这个 server")
                    Button(action: onRetry) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("重新启动")
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("删除")

                    Toggle("", isOn: Binding(get: { state != .disabled }, set: onToggle))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            if isExpanded, !state.tools.isEmpty {
                toolList
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var stateBadge: some View {
        switch state {
        case .disabled:
            badge(text: "已停用", tint: .secondary)
        case .preparing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Preparing…")
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.orange.opacity(0.15)))
            .foregroundStyle(.orange)
        case .ready(let tools):
            badge(text: "Ready · \(tools.count)", tint: .green)
        case .error:
            badge(text: "Error", tint: .red)
        }
    }

    private func badge(text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(tint.opacity(0.15)))
            .foregroundStyle(tint)
    }

    private var toolList: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("可用工具")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(state.tools) { tool in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "hammer")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(tool.name)
                        .font(.system(size: 11, design: .monospaced))
                    if let description = tool.description, !description.isEmpty {
                        Text(description)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
    }
}

// MARK: - 手动添加配置

private struct MCPManualConfigSheet: View {
    @Binding var text: String
    let errorMessage: String?
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var validationError: String? { MCPStore.validate(text) }

    var body: some View {
        ModalSheet(title: "Configure Manually", onClose: onCancel) {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.shield")
                        .foregroundStyle(.orange)
                    Text("MCP server 是本地可执行程序，会以你的身份运行。请只粘贴来源可信的配置，确认前留意 command 与 args。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)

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
        if let errorMessage, !errorMessage.isEmpty {
            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if let validationError {
            Label(validationError, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else {
            Label("JSON 格式正确", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}

// MARK: - 编辑配置文件

/// 「编辑配置文件」：直接编辑 `mcp.json` 原文。清空即视为删除全部 server。
private struct MCPConfigEditorSheet: View {
    @Binding var text: String
    @Binding var selection: TextSelection?
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isClearing: Bool { trimmed.isEmpty }
    private var validationError: String? { isClearing ? nil : MCPStore.validate(text) }

    var body: some View {
        ModalSheet(title: "编辑配置文件", onClose: onCancel) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                    Text(MCPStore.globalPath)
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

                TextEditor(text: $text, selection: $selection)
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
            Label("内容为空：确认后将清空全部 MCP server", systemImage: "trash")
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            Label("JSON 格式正确", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}
