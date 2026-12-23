import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var vm = AppViewModel()
    @State private var showingSettings = false
    @State private var showingLogs = false
    @State private var showingContext = false

    var body: some View {
        NavigationSplitView {
            SidebarView(
                vm: vm,
                onOpenSettings: { showingSettings = true }
            )
                .navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 320)
        } detail: {
            mainColumn
        }
        .sheet(isPresented: $showingSettings) {
            ModalSheet(title: "设置", onClose: { showingSettings = false }) {
                SettingsView(vm: vm)
            }
            .frame(minWidth: 720, minHeight: 620)
        }
        .sheet(isPresented: $showingLogs) {
            ModalSheet(title: "运行日志", onClose: { showingLogs = false }) {
                LogCenterView(vm: vm)
            }
            .frame(minWidth: 760, minHeight: 620)
        }
        .sheet(isPresented: $showingContext) {
            ModalSheet(title: "上下文管理", onClose: { showingContext = false }) {
                ContextView(vm: vm)
            }
            .frame(minWidth: 640, minHeight: 620)
        }
        .sheet(
            isPresented: Binding(
                get: { vm.pendingConnectProvider != nil },
                set: { if !$0 { vm.cancelConnectProvider() } }
            )
        ) {
            if let providerID = vm.pendingConnectProvider {
                ConnectProviderSheet(
                    providerID: providerID,
                    onConnect: { key in vm.connectCloudProvider(apiKey: key) },
                    onCancel: { vm.cancelConnectProvider() }
                )
            }
        }
        .onChange(of: vm.settings) { _, _ in vm.saveSettings() }
        .onAppear {
            vm.refreshModels()
            vm.refreshSkills()
        }
        .toolbar {
            ToolbarItemGroup {
                if vm.isRunning {
                    Button {
                        vm.stop()
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                    }
                    .keyboardShortcut(".", modifiers: .command)
                    .help("中止当前任务（⌘.）")
                }

                Menu {
                    Button {
                        vm.chooseWorkspace()
                    } label: {
                        Label("选择工作区", systemImage: "folder")
                    }

                    Button {
                        showingContext = true
                    } label: {
                        Label("上下文管理", systemImage: "gauge.with.dots.needle.33percent")
                    }

                    Button {
                        showingLogs = true
                    } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }

                    Divider()

                    Button {
                        vm.refreshModels()
                    } label: {
                        Label("刷新模型", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .help("工作区、上下文和日志入口")
            }
        }
    }

    private var mainColumn: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                RunHeader(vm: vm)
                    .layoutPriority(1)
                Divider()
                // 用 GeometryReader 锁定 VStack 高度为窗口内容高度，否则 ScrollView
                // 会拿到「无限高」提议、把内容高度泄漏出来把整列撑破（审批卡随之飞出窗口）。
                TranscriptView(vm: vm)
                    .layoutPriority(0)
                Divider()
                Composer(vm: vm)
                    .layoutPriority(1)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .navigationTitle("本地模型客户端")
    }
}

// MARK: - 通用弹窗外框

/// 所有弹窗统一走这里：顶部固定一条标题栏，右上角永远有一个可按的关闭按钮，
/// 不依赖 sheet 里的 toolbar（在 sheet 中不可靠），保证任何弹窗都能被关闭。
struct ModalSheet<Content: View>: View {
    let title: String
    let onClose: () -> Void
    let content: Content

    init(title: String, onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.onClose = onClose
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭")
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            content
        }
    }
}

// MARK: - 连接云端服务

/// 切换到云端服务且尚未填写 API Key 时弹出的连接窗：
/// 输入 Key → Continue 保存并刷新该服务的模型列表。
private struct ConnectProviderSheet: View {
    let providerID: String
    let onConnect: (String) -> Void
    let onCancel: () -> Void
    @State private var apiKey = ""

    private var preset: ProviderPreset { ProviderPreset.preset(for: providerID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Connect to \(preset.name)")
                        .font(.headline)
                    Text("Enter your \(preset.name) API Key to connect your account and use \(preset.name) models.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("\(preset.name) API Key")
                    .font(.caption.weight(.semibold))
                SecureField("粘贴你的 API Key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            HStack {
                Button("取消") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue") { onConnect(apiKey) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

// MARK: - 顶部状态条

private struct RunHeader: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: vm.isRunning ? "brain" : "brain.head.profile")
                .foregroundStyle(vm.isRunning ? Color.accentColor : Color.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.isRunning ? "正在执行任务" : "准备就绪")
                    .font(.system(size: 12, weight: .semibold))
                Text(vm.workspacePath.isEmpty ? "未选择工作区" : (vm.workspacePath as NSString).lastPathComponent)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if vm.isRunning {
                Text("第 \(max(vm.stepIndex, 1)) / \(vm.stepTotal) 步")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                ProgressView()
                    .controlSize(.small)
            }

            Text(vm.statusMessage)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

// MARK: - 模型切换器

/// 输入框里的模型切换入口：列出本地服务返回的全部模型，点选即切换。
private struct ModelPickerButton: View {
    @Bindable var vm: AppViewModel
    @State private var showingPicker = false
    @State private var query = ""

    /// 当前服务预设名，用于拼出「Ollama / 模型名」这样的展示串。
    private var providerName: String {
        ProviderPreset.preset(for: vm.providerID).name
    }

    private var filtered: [RemoteModel] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return vm.availableModels }
        return vm.availableModels.filter {
            $0.id.localizedCaseInsensitiveContains(keyword)
                || $0.title.localizedCaseInsensitiveContains(keyword)
        }
    }

    /// 正在搜索关键词（此时不展示置顶的最近使用）。
    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 置顶的最近使用模型（最多 3 个）。
    private var recentItems: [RecentModel] {
        Array(vm.recentModels.prefix(3))
    }

    /// 当前服务联动列表：排除已置顶的最近使用项，避免重复展示。
    private var listModels: [RemoteModel] {
        guard !isSearching else { return filtered }
        let pinned = Set(recentItems.map(\.model))
        return filtered.filter { !pinned.contains($0.id) }
    }

    /// 展示名：优先用在线列表里的完整名（含版本号），取不到则回退模型名。
    private func displayTitle(for id: String) -> String {
        vm.availableModels.first { $0.id == id }?.title ?? id
    }

    /// 展示串：有版本号时附在名字后面。
    private func displayString(for id: String) -> String {
        guard let item = vm.availableModels.first(where: { $0.id == id }), let badge = item.badge else {
            return displayTitle(for: id)
        }
        return "\(item.title)（\(badge)）"
    }

    var body: some View {
        Button {
            showingPicker = true
            if vm.availableModels.isEmpty { vm.refreshModels() }
        } label: {
            HStack(spacing: 5) {
                Text("\(providerName) / \(displayString(for: vm.resolvedModel))")
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vm.isRunning)
        .help("切换模型")
        .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
            pickerContent
        }
    }

    private var pickerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("选择模型")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if vm.isRefreshingModels {
                    ProgressView()
                        .controlSize(.small)
                }
                Button {
                    vm.refreshModels()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .disabled(vm.isRefreshingModels)
                .help("刷新模型列表")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            // 服务切换：点选不同预设，联动重置模型；切到未连接的云端服务会弹出 Connect 窗。
            HStack(spacing: 8) {
                Text("服务")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Menu {
                    ForEach(ProviderPreset.all) { preset in
                        Button {
                            vm.switchProvider(preset.id)
                            query = ""
                        } label: {
                            if preset.id == vm.providerID {
                                Label(preset.name, systemImage: "checkmark")
                            } else {
                                Text(preset.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(providerName)
                            .font(.system(size: 12))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if vm.availableModels.count > 8 {
                TextField("搜索模型", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                Divider()
            }

            if listModels.isEmpty && (isSearching || (recentItems.isEmpty && vm.favoriteModels.isEmpty)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(vm.availableModels.isEmpty ? "还没有获取到模型" : "没有匹配的模型")
                        .font(.system(size: 12, weight: .medium))
                    Text(vm.availableModels.isEmpty
                         ? "确认服务已连接并启动，然后点右上角刷新。"
                         : "换个关键词试试。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        // 二级标题：「我的模型」收藏置顶。
                        if !isSearching, !vm.favoriteModels.isEmpty {
                            sectionLabel("我的模型")
                            ForEach(vm.favoriteModels) { item in
                                favoriteRow(item)
                            }
                            Divider()
                                .padding(.vertical, 2)
                        }

                        // 二级标题：最近使用置顶（最多 3 个）。
                        if !isSearching, !recentItems.isEmpty {
                            sectionLabel("Recent")
                            ForEach(recentItems) { item in
                                recentRow(item)
                            }
                            Divider()
                                .padding(.vertical, 2)
                        }

                        ForEach(listModels) { item in
                            modelRow(
                                title: displayString(for: item.id),
                                subtitle: nil,
                                isSelected: item.id == vm.model
                            ) {
                                vm.selectModel(item.id)
                                showingPicker = false
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 260)
            }
        }
        .frame(width: 280)
    }

    /// 分区小标题（Recent / 我的模型）。
    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 10)
            .padding(.top, 2)
    }

    /// 一行模型：勾选态 + 名称（+ 可选副标题）。
    private func modelRow(
        title: String,
        subtitle: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(title)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }

    /// 最近使用行：跨服务时在名称后标注服务名。
    private func recentRow(_ item: RecentModel) -> some View {
        let isCurrent = item.model == vm.model && item.providerID == vm.providerID
        let subtitle = item.providerID == vm.providerID
            ? nil
            : ProviderPreset.preset(for: item.providerID).name
        return modelRow(title: displayString(for: item.model), subtitle: subtitle, isSelected: isCurrent) {
            vm.selectRecentModel(item)
            showingPicker = false
        }
    }

    /// 「我的模型」行：收藏项自带展示名与版本号快照，跨服务时标注服务名。
    private func favoriteRow(_ item: SavedModel) -> some View {
        let isCurrent = item.model == vm.model && item.providerID == vm.providerID
        let subtitle = item.providerID == vm.providerID
            ? nil
            : ProviderPreset.preset(for: item.providerID).name
        let title = item.badge.map { "\(item.title)（\($0)）" } ?? item.title
        return modelRow(title: title, subtitle: subtitle, isSelected: isCurrent) {
            vm.selectSavedModel(item)
            showingPicker = false
        }
    }
}

// MARK: - 输入区

private struct Composer: View {
    @Bindable var vm: AppViewModel
    @State private var isDropTargeted = false

    private var canRun: Bool {
        let hasText = !vm.taskInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !vm.isRunning
            && (hasText || !vm.pendingAttachments.isEmpty)
            && !vm.workspacePath.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vm.workspacePath.isEmpty {
                Label("先选择工作区", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            composerBox
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.bar)
    }

    /// 单块圆角输入容器：上方多行输入，下方「+ / 模型 / 发送」工具栏。
    private var composerBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 需要人工确认时，不再弹阻塞式窗口，而是内嵌在输入框容器内部确认。
            if let request = vm.pendingApproval {
                InlineApprovalCard(
                    request: request,
                    onApprove: {
                        vm.approvePending()
                    },
                    onDeny: {
                        vm.denyPending()
                    },
                    onAlwaysAllow: {
                        vm.approvePendingAlways()
                    }
                )
            }

            if !vm.pendingAttachments.isEmpty || !vm.authorizedItems.isEmpty {
                attachmentChips
            }

            ChatTextEditor(
                text: $vm.taskInput,
                placeholder: "Ask anything, / for commands, @ for context...",
                isEnabled: !vm.isRunning,
                onSubmit: submit
            )
            .frame(minHeight: 26, maxHeight: 165)

            HStack(spacing: 10) {
                addMenu
                ModelPickerButton(vm: vm)
                Spacer(minLength: 8)
                sendButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.10),
                    lineWidth: isDropTargeted ? 2 : 1
                )
        )
        .overlay(alignment: .bottomLeading) {
            if isDropTargeted {
                Label("松手即可附加文件并授权模型访问", systemImage: "paperclip.circle.fill")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    .padding(10)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            vm.handleDroppedFileProviders(providers)
        }
    }

    /// 「+」入口：上传文件、粘贴图片；其他能力后续再扩展。
    private var addMenu: some View {
        Menu {
            Button {
                vm.chooseAttachments()
            } label: {
                Label("Images and files", systemImage: "photo.on.rectangle.angled")
            }
            .keyboardShortcut("u", modifiers: .command)

            Button {
                vm.attachFromPasteboard()
            } label: {
                Label("Paste image", systemImage: "doc.on.clipboard")
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(vm.isRunning)
        .help("添加图片或文件")
    }

    private var sendButton: some View {
        Button {
            if vm.isRunning {
                vm.stop()
            } else {
                submit()
            }
        } label: {
            Image(systemName: vm.isRunning ? "stop.fill" : "arrow.up")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(vm.isRunning
                              ? Color.red.opacity(0.85)
                              : (canRun ? Color.accentColor : Color.secondary.opacity(0.35)))
                )
        }
        .buttonStyle(.plain)
        .disabled(!vm.isRunning && !canRun)
        .help(vm.isRunning ? "停止" : "发送（↩ 发送 · ⇧↩ 换行）")
    }

    private func submit() {
        guard canRun else { return }
        vm.start()
    }

    private var attachmentChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(vm.pendingAttachments) { attachment in
                    inlineAttachmentChip(attachment)
                }

                ForEach(vm.authorizedItems) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(item.isDirectory ? .orange : .blue)
                        Text(item.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Button {
                            vm.removeAuthorizedItem(id: item.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isRunning)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.primary.opacity(0.06))
                    )
                }
            }
        }
    }

    /// 内联附件 chip：有缩略图就展示缩略图（图片），否则退化为带图标的名字 chip。
    @ViewBuilder
    private func inlineAttachmentChip(_ attachment: ChatAttachment) -> some View {
        HStack(spacing: 6) {
            if let thumbnail = attachment.thumbnail, let image = Self.decodeImage(thumbnail) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: "doc.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.purple)
            }
            Text(attachment.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Button {
                vm.removePendingAttachment(attachment.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .disabled(vm.isRunning)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.accentColor.opacity(0.12))
        )
    }

    private static func decodeImage(_ base64: String) -> NSImage? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return NSImage(data: data)
    }
}

// MARK: - 多行输入框

/// 多行输入框：回车发送、Shift+回车换行。
/// 用 NSTextView 实现，才能精确拦截回车，并让占位提示与光标位置严格对齐。
private struct ChatTextEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isEnabled: Bool
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let textView = PlaceholderTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.textContainerInset = NSSize(width: 2, height: 8)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView

        textView.string = text
        textView.placeholder = placeholder
        textView.onSubmit = onSubmit
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? PlaceholderTextView else { return }
        textView.placeholder = placeholder
        textView.onSubmit = onSubmit
        textView.isEditable = isEnabled
        if textView.string != text {
            textView.string = text
        }
        textView.needsDisplay = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let parent: ChatTextEditor

        init(_ parent: ChatTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            textView.needsDisplay = true
        }
    }
}

/// 带占位提示的 NSTextView：占位文字按正文同一套排版参数绘制，保证与光标精确对齐。
private final class PlaceholderTextView: NSTextView {
    var placeholder: String = ""
    var onSubmit: (() -> Void)?

    override func insertNewline(_ sender: Any?) {
        // 输入法联想/候选未确认时（如中文），回车交还系统处理。
        if hasMarkedText() || NSEvent.modifierFlags.contains(.shift) {
            super.insertNewline(sender)
        } else {
            onSubmit?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        placeholder.draw(
            at: NSPoint(x: inset.width + padding, y: inset.height),
            withAttributes: [
                .font: font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
        )
    }
}

// MARK: - 侧边栏

private struct SidebarView: View {
    @Bindable var vm: AppViewModel
    let onOpenSettings: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(vm.allSessions) { item in
                    SessionSidebarRow(
                        vm: vm,
                        session: item,
                        isCurrent: item.id == vm.session.id
                    )
                }
            } header: {
                HStack(spacing: 8) {
                    Text("会话")
                    Spacer()
                    Button {
                        vm.startNewSession()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunning)
                    .help("新增会话")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            settingsFooter
        }
    }

    /// 侧边栏最下方的「设置」入口：不带分组标题，仅一个入口按钮。
    private var settingsFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button(action: onOpenSettings) {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
    }
}

// MARK: - 侧边栏 · 会话行

/// 侧边栏里的单个会话：点击切换，右键删除；当前会话只做标记不可点。
private struct SessionSidebarRow: View {
    @Bindable var vm: AppViewModel
    let session: ConversationSession
    let isCurrent: Bool

    var body: some View {
        Button {
            guard !isCurrent, !vm.isRunning else { return }
            vm.loadSession(session)
        } label: {
            rowMain
                .padding(.leading, 8)
                .padding(.trailing, isCurrent ? 28 : 48)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vm.isRunning)
        // 重命名 / 删除叠在整行按钮之上，点击图标走各自动作，点击其他任意位置切换会话。
        .overlay(alignment: .trailing) {
            HStack(spacing: 6) {
                Button {
                    vm.renameSession(session)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("重命名会话")

                if !isCurrent {
                    Button {
                        vm.deleteSession(session)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除会话")
                }
            }
            .padding(.trailing, 8)
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isCurrent ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .contextMenu {
            Button("重命名会话") {
                vm.renameSession(session)
            }
        }
    }

    private var rowMain: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                .font(.system(size: 12))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(session.title)
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isCurrent, vm.pendingApproval != nil {
                        // 等待用户确认时，会话行直接挂一个 waiting 标记。
                        Text("等待确认")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .lineLimit(1)
                    } else if isCurrent {
                        Text("（当前）")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
    }

    private var subtitle: String {
        "\(session.turnCount) 轮 · \(Self.formatter.string(from: session.updatedAt))"
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()
}

// MARK: - 人工审批（内联）

/// 审批不再用阻塞式弹窗：直接内联在输入框上方，其余界面（会话侧栏等）照常可用。
private struct InlineApprovalCard: View {
    let request: ApprovalRequest
    let onApprove: () -> Void
    let onDeny: () -> Void
    /// 「总是允许」：放行并把命令加入自动放行清单。仅命令类审批需要，其余传 nil。
    let onAlwaysAllow: (() -> Void)?

    /// 只有命令被策略拦截时才提供「总是允许」。
    private var isCommandApproval: Bool {
        if case .execute(.command(_, _, _)) = request.intent { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: request.tool.symbolName)
                    .font(.system(size: 14))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title)
                        .font(.system(size: 12, weight: .semibold))
                    Text(request.tool.displayName + (request.summary.isEmpty ? "" : " · \(request.summary)"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
            }

            if !request.detail.isEmpty {
                Text(request.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            switch request.intent {
            case .execute(.command(_, _, let displayText)):
                inlineCode(displayText)

            case .execute(.write(_)):
                if let change = request.change {
                    ScrollView {
                        DiffView(change: change)
                    }
                    .frame(maxHeight: 180)
                }

            case .authorizePath(let path):
                inlineCode(path)
            }

            HStack(spacing: 8) {
                Text("拒绝后模型会收到拒绝结果并尝试其他方案。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                if isCommandApproval, let onAlwaysAllow {
                    Button("总是允许") { onAlwaysAllow() }
                        .help("放行并把它加入自动放行清单，之后同类命令自动通过（可在设置里修改）")
                }
                Button("拒绝", role: .cancel) { onDeny() }
                    .keyboardShortcut(.escape, modifiers: [])
                Button(request.confirmTitle) { onApprove() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.10)))
        .overlay(
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    /// 内联展示一段可复制的命令 / 路径。
    private func inlineCode(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
    }
}
