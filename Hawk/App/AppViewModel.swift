import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

// MARK: - 可持久化的设置

/// 界面上所有可调参数。整体以 JSON 存进 UserDefaults，换机器时导出这一份即可。
struct AppSettings: Codable, Equatable, Sendable {
    var providerID: String = "ollama"
    var baseURL: String = ""
    var apiKey: String = ""
    var model: String = "qwen2.5-coder:14b"
    /// 各云端服务单独保存的 API Key（providerID -> key），切换预设不互相覆盖。
    var providerAPIKeys: [String: String] = [:]
    var dialect: String = ToolDialect.auto.rawValue
    var workspacePath: String = ""
    var allowWrite: Bool = true
    var maxSteps: Int = 25
    var temperature: Double = 0.1
    var timeout: Double = 300
    /// 自动放行总开关：关闭后所有命令都需人工确认。
    var autoRunEnabled: Bool = true
    /// 自动放行清单（每行一条）。留空表示使用内置默认的低敏感清单；非空则以这里为准。
    var autoRunRulesText: String = ""
    var extraDangerousText: String = ""
    var customSkillPaths: [String] = []
    /// Skill 上传目录：导入/更新的 Skill 会复制到这里。
    var skillsLibraryPath: String = ""
    /// 被用户停用的 Skill 路径。停用的 Skill 仍展示，但不参与模型路由与注入。
    var disabledSkillPaths: [String] = []
    /// 上下文缓存池：最多带入多少轮历史对话。
    var contextTurnLimit: Int = 6
    /// 上下文缓存池：历史对话的总字符预算。
    var contextCharBudget: Int = 16000
    /// 超预算时是否自动裁剪更早的历史。
    var autoTrimContext: Bool = true
    /// 被用户停用的规则文件路径（全局 / 项目）。停用的规则不参与装载。
    var disabledRulePaths: [String] = []
    /// 生命周期 Hook 是否在沙箱中执行（禁止文件写入）。
    var hooksRunInSandbox: Bool = false
    /// 是否允许 Hawk 发送系统通知（用户手动总开关，独立于系统授权）。
    var notificationsEnabled: Bool = true
}

/// 选择器里「最近使用」置顶项：记录模型所属服务，便于跨服务快速回切。
struct RecentModel: Codable, Equatable, Sendable, Hashable, Identifiable {
    var providerID: String
    var model: String

    var id: String { "\(providerID)::\(model)" }
}

/// 「我的模型」收藏项：`model` 用于请求，`title`/`badge` 用于展示（保存时快照，避免依赖在线列表）。
struct SavedModel: Codable, Equatable, Sendable, Hashable, Identifiable {
    var providerID: String
    var model: String
    var title: String
    var badge: String?

    var id: String { "\(providerID)::\(model)" }
}

// MARK: - 待确认的动作

struct ApprovalRequest: Identifiable, Sendable {
    enum Intent: Sendable {
        case execute(PendingAction)
        case authorizePath(String)
    }

    var id: UUID
    var tool: AgentTool
    var title: String
    var summary: String
    var detail: String
    var confirmTitle: String
    var intent: Intent
    var change: FileChange?
}

struct AuthorizedItem: Identifiable, Equatable, Sendable, Codable {
    let path: String
    let isDirectory: Bool

    init(path: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
    }

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

struct SkillMountStatus: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let source: String
    let path: String
    let count: Int
    let isWorkspaceScoped: Bool
    let isCurrentUploadTarget: Bool

    init(
        title: String,
        source: String,
        path: String,
        count: Int,
        isWorkspaceScoped: Bool,
        isCurrentUploadTarget: Bool
    ) {
        self.id = path
        self.title = title
        self.source = source
        self.path = path
        self.count = count
        self.isWorkspaceScoped = isWorkspaceScoped
        self.isCurrentUploadTarget = isCurrentUploadTarget
    }
}

// MARK: - 记忆

/// 一个可装载的记忆文件（全局或项目内）。
struct MemoryFile: Identifiable, Equatable, Sendable {
    let title: String
    let path: String

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

// MARK: - 规则

/// 一个可装载的规则文件（全局或项目内）。
///
/// 规则是「硬性约束」：每轮任务都会常驻注入，优先级高于记忆与技能，除非用户当前指令明确推翻。
struct RuleFile: Identifiable, Equatable, Sendable {
    /// 展示用标题（全局规则，或项目规则文件名）。
    let title: String
    /// 作用域：全局，或项目名。
    let scope: String
    let path: String

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    var isGlobal: Bool { scope == "全局" }
}

/// 规则的作用域。
enum RuleScope: String, CaseIterable, Sendable, Identifiable {
    case global
    case project

    var id: String { rawValue }
    var label: String { self == .global ? "全局规则" : "项目规则" }
}

/// 一条规则的元数据：描述 + 去掉 frontmatter 后的正文。
struct RuleMeta: Equatable, Sendable {
    var description: String = ""
    var body: String = ""
}

// MARK: - 上下文用量

/// 上下文缓存池的实时用量，供「上下文管理」面板展示。
struct ContextUsage: Equatable, Sendable {
    /// 全部历史轮数（含未进入模型的部分）
    var totalTurns = 0
    /// 实际会带进模型的轮数
    var activeTurns = 0
    /// 带进模型的字符数
    var characters = 0
    /// 字符预算
    var charBudget = 0
    /// 粗略 token 估算（按 1 token ≈ 3 字符）
    var estimatedTokens = 0
    /// 因预算被裁掉的轮数
    var trimmedTurns = 0

    var usageRatio: Double {
        guard charBudget > 0 else { return 0 }
        return min(1, Double(characters) / Double(charBudget))
    }
}

// MARK: - 上下文预算分配

/// 每轮实际拼给模型的各构件字符占用（供「上下文预算分配」展示）。
///
/// 与 `ContextUsage`（只看历史缓存池）不同，这里覆盖整条上下文：规则 / 记忆 / 技能索引 /
/// 历史摘要 / 历史对话 / 系统提示，用来观察预算被谁吃掉。
struct ContextBreakdown: Equatable, Sendable {
    var rules = 0
    var memory = 0
    var skills = 0
    var summary = 0
    var history = 0
    var system = 0

    var total: Int { rules + memory + skills + summary + history + system }
    var estimatedTokens: Int { total / 3 }

    /// 有序分段，便于界面按固定顺序渲染。
    var parts: [(label: String, value: Int)] {
        [
            ("规则", rules),
            ("记忆", memory),
            ("技能索引", skills),
            ("历史摘要", summary),
            ("历史对话", history),
            ("系统提示", system),
        ]
    }
}

// MARK: - 视图模型

/// 获得焦点时光标停在文本末尾的输入框：重命名会话时直接接在原名称后面编辑。
private final class TrailingCaretTextField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let focused = super.becomeFirstResponder()
        if let editor = currentEditor() as? NSTextView {
            let end = (stringValue as NSString).length
            editor.selectedRange = NSRange(location: end, length: 0)
            editor.scrollRangeToVisible(editor.selectedRange)
        }
        return focused
    }
}

/// App 的状态机：持有设置、转录、待审批动作，并把 `AgentEngine` 的事件流翻译成界面状态。
@MainActor
@Observable
final class AppViewModel {

    // MARK: 设置项

    var providerID: String = "ollama"
    var baseURL: String = ""
    var apiKey: String = ""
    var model: String = "qwen2.5-coder:14b"
    /// 各云端服务单独保存的 API Key。
    var providerAPIKeys: [String: String] = [:]
    var dialect: ToolDialect = .auto
    var workspacePath: String = ""
    var allowWrite: Bool = true
    var maxSteps: Int = 25
    var temperature: Double = 0.1
    var timeout: Double = 300
    var autoRunEnabled: Bool = true
    var autoRunRulesText: String = ""
    var extraDangerousText: String = ""

    // MARK: 运行状态

    var transcript: [TranscriptItem] = []
    var taskInput: String = ""
    var isRunning = false
    var stepIndex = 0
    var stepTotal = 0
    var scrollTick = 0
    var statusMessage = "就绪"
    var runPhaseTitle = "等待开始"
    var runPhaseDetail = "选择工作区后，输入你的任务并发送。"
    var availableModels: [RemoteModel] = []
    var isRefreshingModels = false
    /// 最近使用的模型（最多 3 个，按最近使用倒序），在选择器顶部置顶展示。
    var recentModels: [RecentModel] = []
    /// 「我的模型」：用户手动收藏、可增删的模型清单，跨服务保留。
    var favoriteModels: [SavedModel] = []
    /// 需要先填 API Key 才能使用的云端服务（触发 Connect 弹窗）。
    var pendingConnectProvider: String? = nil
    var pendingApproval: ApprovalRequest?
    /// 正在等待用户确认的工具条目 id：用于把中转区的对应工具行标成「等待确认」。
    var waitingApprovalRunID: UUID?
    var authorizedItems: [AuthorizedItem] = []
    /// 本轮用户上传/选择、以「路径授权」方式附加的原始路径（内存态）。
    /// 仅用于在对话气泡里如实展示「用户传了什么」，随下一轮发送后清空。
    var pendingUploadedPaths: [String] = []
    /// 待发送的多模态附件（内存态，含原始字节），随下一轮请求内联给模型。
    var pendingAttachments: [ChatAttachment] = []
    var availableSkills: [RegisteredSkill] = []
    var isRefreshingSkills = false
    var customSkillPaths: [String] = []
    var skillsLibraryPath: String = ""
    /// 被用户停用的 Skill 路径。停用的 Skill 仍展示在面板里，但不注入给模型。
    var disabledSkillPaths: [String] = []
    var contextTurnLimit: Int = 6
    var contextCharBudget: Int = 16000
    var autoTrimContext: Bool = true
    /// 被用户停用的规则文件路径；停用的不参与装载，但保留在面板里。
    var disabledRulePaths: [String] = []
    var hooksRunInSandbox: Bool = false
    /// 是否允许 Hawk 发送系统通知（用户手动总开关）。
    var notificationsEnabled: Bool = true

    // MARK: 生命周期 Hook

    /// 三层配置合并后的最终 Hook 列表（内置 < 全局 < 项目），供设置面板展示。
    var resolvedHooks: [ResolvedHook] = []
    /// 最近的 Hook 执行记录，供「查看执行日志」回溯。
    var hookLogs: [HookExecutionRecord] = []

    // MARK: MCP

    /// 本地 MCP server 的生命周期管理器（状态在面板里实时可见）。
    var mcpManager = MCPManager()

    // MARK: 会话

    /// 当前会话的完整记录（聊天 + 执行日志），会随任务推进实时落盘。
    var session = ConversationSession()
    /// 历史会话（不含当前会话），按更新时间倒序。
    var archivedSessions: [ConversationSession] = []
    /// 当前选中的 Agent：nil 表示主会话（Manager），否则为某个子 Agent 的 id。用于分屏高亮。
    var selectedAgentID: UUID?
    /// 本轮任务在 `session.items` 中的起始下标，用于把「结果摘要」限定在本轮。
    private var currentTurnStart = 0

    // MARK: 私有

    private static let defaultsKey = "MyApp.settings.v1"
    private static let currentSessionKey = "MyApp.currentSessionID"
    private static let recentModelsKey = "MyApp.recentModels.v1"
    private static let favoriteModelsKey = "MyApp.favoriteModels.v1"

    private var runTask: Task<Void, Never>?
    /// 切到未连接云端服务时的回滚快照：取消连接后恢复，避免 UI 已切换但无有效 Key。
    private struct ProviderSnapshot {
        var providerID: String
        var baseURL: String
        var model: String
        var apiKey: String
        var availableModels: [RemoteModel]
    }

    private var pendingConnectRollback: ProviderSnapshot?
    private var approvalContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var streamingItemID: UUID?
    private var activeAuthorizedItems: [AuthorizedItem] = []
    /// 本轮用户显式附加的目标路径（不含技能目录等运行时权限）。
    private var userTaskAuthorizedItems: [AuthorizedItem] = []
    /// 上一次技能扫描的指纹，用于避免重复打点。
    private var lastSkillScanSignature: String?
    /// 本轮实际提供给 skill 工具的技能目录快照。
    private var currentTurnSkills: [RegisteredSkill] = []
    private var currentTurnTriggeredSkillIDs = Set<String>()
    private var didLogCurrentTurnSkillRate = false
    private var currentTurnHistoryPolicy = "常规上下文"
    private var currentTurnHistoryRoundCount: Int?

    init() {
        apply(AppViewModel.loadStoredSettings())
        recentModels = AppViewModel.loadRecentModels()
        favoriteModels = AppViewModel.loadFavoriteModels()

        let identifier = UserDefaults.standard.string(forKey: Self.currentSessionKey)
            .flatMap(UUID.init(uuidString:))
        let sessions = AppViewModel.loadSessions()
        if let identifier, let existing = sessions.first(where: { $0.id == identifier }) {
            session = existing
            if workspacePath.isEmpty { workspacePath = existing.workspacePath }
        } else {
            session = ConversationSession(workspacePath: workspacePath)
        }
        archivedSessions = sessions.filter { $0.id != session.id }
        transcript = session.items

        reloadHooks()
        hookLogs = HookStore.loadLogs()
    }

    private static func loadStoredSettings() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let saved = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return saved
    }

    private static func loadRecentModels() -> [RecentModel] {
        guard let data = UserDefaults.standard.data(forKey: recentModelsKey),
              let list = try? JSONDecoder().decode([RecentModel].self, from: data) else {
            return []
        }
        return list
    }

    private func persistRecentModels() {
        guard let data = try? JSONEncoder().encode(recentModels) else { return }
        UserDefaults.standard.set(data, forKey: Self.recentModelsKey)
    }

    private static func loadFavoriteModels() -> [SavedModel] {
        guard let data = UserDefaults.standard.data(forKey: favoriteModelsKey),
              let list = try? JSONDecoder().decode([SavedModel].self, from: data) else {
            return []
        }
        return list
    }

    private func persistFavoriteModels() {
        guard let data = try? JSONEncoder().encode(favoriteModels) else { return }
        UserDefaults.standard.set(data, forKey: Self.favoriteModelsKey)
    }

    // MARK: - 派生值

    var resolvedBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ProviderPreset.preset(for: providerID).baseURL
    }

    var resolvedAPIKey: String {
        // 当前填写的 Key 优先；为空则回退到按服务独立保存的 Key，最后才是预设默认。
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let stored = providerAPIKeys[providerID], !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stored
        }
        return ProviderPreset.preset(for: providerID).apiKey
    }

    /// 实际发给模型服务的模型名：用户填了就用用户的，空了回退到当前预设的默认模型。
    var resolvedModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ProviderPreset.preset(for: providerID).defaultModel
    }

    /// 编辑子 Agent 时可选的全部模型：与当前服务一致（子 Agent 沿用会话的服务端点）。
    /// 合并「我的模型」收藏 + 最近使用 + 当前服务在线列表，按模型名去重，展示名优先用在线列表。
    var selectableModels: [RemoteModel] {
        var result: [RemoteModel] = []
        var seen = Set<String>()

        func append(_ id: String, title: String?, badge: String?) {
            guard !id.isEmpty, seen.insert(id).inserted else { return }
            result.append(RemoteModel(id: id, title: title, badge: badge))
        }

        for fav in favoriteModels where fav.providerID == providerID {
            append(fav.model, title: fav.title, badge: fav.badge)
        }
        for recent in recentModels where recent.providerID == providerID {
            let hit = availableModels.first { $0.id == recent.model }
            append(recent.model, title: hit?.title, badge: hit?.badge)
        }
        for item in availableModels {
            append(item.id, title: item.title, badge: item.badge)
        }
        return result
    }

    /// 用户自定义的自动放行清单：留空表示尚未自定义（回落到内置默认）。
    var autoRunCommands: [String] { splitLines(autoRunRulesText) }
    /// 实际生效的自动放行清单：用户未自定义时回落到内置默认低敏感集合。
    var effectiveAutoRunCommands: [String] {
        autoRunCommands.isEmpty ? SafetyGuard.defaultAutoRunCommands : autoRunCommands
    }
    var extraDangerousPatterns: [String] { splitLines(extraDangerousText) }

    private func splitLines(_ text: String) -> [String] {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 供界面监听并自动落盘（`onChange(of: vm.settings)`）。
    var settings: AppSettings {
        AppSettings(
            providerID: providerID,
            baseURL: baseURL,
            apiKey: apiKey,
            model: model,
            providerAPIKeys: providerAPIKeys,
            dialect: dialect.rawValue,
            workspacePath: workspacePath,
            allowWrite: allowWrite,
            maxSteps: maxSteps,
            temperature: temperature,
            timeout: timeout,
            autoRunEnabled: autoRunEnabled,
            autoRunRulesText: autoRunRulesText,
            extraDangerousText: extraDangerousText,
            customSkillPaths: customSkillPaths,
            skillsLibraryPath: skillsLibraryPath,
            disabledSkillPaths: disabledSkillPaths,
            contextTurnLimit: contextTurnLimit,
            contextCharBudget: contextCharBudget,
            autoTrimContext: autoTrimContext,
            disabledRulePaths: disabledRulePaths,
            hooksRunInSandbox: hooksRunInSandbox,
            notificationsEnabled: notificationsEnabled
        )
    }

    func loadSettings() {
        apply(AppViewModel.loadStoredSettings())
    }

    func saveSettings() {
        // 手动填写的 API Key 同步到按服务独立存储，避免切换预设后丢失。
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            providerAPIKeys[providerID] = key
        }
        // 通知开关一改就同步给通知器，无需等下次启动。
        Notifier.shared.isManuallyEnabled = notificationsEnabled
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    private func apply(_ saved: AppSettings) {
        providerID = saved.providerID
        baseURL = saved.baseURL
        apiKey = saved.apiKey
        model = saved.model
        providerAPIKeys = saved.providerAPIKeys
        dialect = ToolDialect(rawValue: saved.dialect) ?? .auto
        workspacePath = saved.workspacePath
        allowWrite = saved.allowWrite
        maxSteps = saved.maxSteps
        temperature = saved.temperature
        timeout = saved.timeout
        autoRunEnabled = saved.autoRunEnabled
        autoRunRulesText = saved.autoRunRulesText
        extraDangerousText = saved.extraDangerousText
        customSkillPaths = saved.customSkillPaths
        skillsLibraryPath = saved.skillsLibraryPath
        disabledSkillPaths = saved.disabledSkillPaths
        contextTurnLimit = saved.contextTurnLimit
        contextCharBudget = saved.contextCharBudget
        autoTrimContext = saved.autoTrimContext
        disabledRulePaths = saved.disabledRulePaths
        hooksRunInSandbox = saved.hooksRunInSandbox
        notificationsEnabled = saved.notificationsEnabled
        // 手动总开关同步给通知器：关闭后 Hawk 自身不再发通知。
        Notifier.shared.isManuallyEnabled = saved.notificationsEnabled
    }

    func resetToDefaults() {
        apply(AppSettings())
    }

    // MARK: - 生命周期 Hook

    var hookStore: HookStore { HookStore(workspacePath: workspacePath) }

    /// 重新合并三层配置。工作区变化或面板里改过配置后调用。
    func reloadHooks() {
        resolvedHooks = hookStore.resolved()
    }

    func hookConfig(for scope: HookScope) -> HookConfig {
        hookStore.load(scope)
    }

    func upsertHook(_ definition: HookDefinition, event: HookEvent, scope: HookScope, replacing previousID: String?) throws {
        try hookStore.upsert(definition, event: event, scope: scope, replacing: previousID)
        reloadHooks()
    }

    func deleteHook(_ hook: ResolvedHook, scope: HookScope) throws {
        try hookStore.remove(id: hook.id, event: hook.event, scope: scope)
        reloadHooks()
    }

    /// 开关状态写到当前面板选中的作用域：在「项目」页关掉一条全局 Hook，
    /// 就等于只对当前项目关闭它。
    func setHookEnabled(_ hook: ResolvedHook, enabled: Bool, scope: HookScope) throws {
        try hookStore.setEnabled(enabled, id: hook.id, scope: scope)
        reloadHooks()
    }

    func importHooks(from url: URL, scope: HookScope) throws {
        let data = try Data(contentsOf: url)
        let incoming = try JSONDecoder().decode(HookConfig.self, from: data)
        try hookStore.mergeImported(incoming, into: scope)
        reloadHooks()
    }

    /// 读取某作用域配置文件的原文，供「编辑配置文件」直接展示。
    /// 文件不存在或为空时给一份空配置模板，保证编辑器里始终有合法起点。
    func hookConfigText(for scope: HookScope) -> String {
        let path = hookStore.path(for: scope)
        if let data = FileManager.default.contents(atPath: path),
           let text = String(data: data, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(HookConfig()),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// 用整份配置文本覆盖某作用域的配置文件；空白文本即清空全部自定义 Hook。
    func replaceHookConfig(with text: String, scope: HookScope) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let config: HookConfig
        if trimmed.isEmpty {
            config = HookConfig()
        } else {
            config = try JSONDecoder().decode(HookConfig.self, from: Data(trimmed.utf8))
        }
        try HookStore.write(config, to: hookStore.path(for: scope))
        reloadHooks()
    }

    func revealHooksFile(for scope: HookScope) {
        let path = hookStore.path(for: scope)
        let url = URL(fileURLWithPath: path)
        // 文件还不存在时先落一个空配置，保证「在访达中显示」有目标。
        if !FileManager.default.fileExists(atPath: path) {
            try? HookStore.write(HookConfig(), to: path)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func clearHookLogs() {
        hookLogs = []
        HookStore.writeLogs([])
    }

    /// 按事件触发 Hook。全部在执行队列里跑，绝不阻塞 agent 主循环。
    private func fireHooks(event: HookEvent, summary: String, error: String?) {
        let hooks = hookStore.enabledHooks(for: event)
        guard !hooks.isEmpty else { return }

        let payload = HookPayload(
            event: event.rawValue,
            sessionID: session.id.uuidString,
            workspace: workspacePath,
            model: resolvedModel,
            summary: Self.singleLineSummary(summary),
            error: error,
            timestamp: ISO8601DateFormatter().string(from: Date())
        )
        let sandboxed = hooksRunInSandbox

        Task { [weak self] in
            let records = await HookRunner.run(hooks, payload: payload, sandboxed: sandboxed)
            guard let self else { return }
            self.appendHookLogs(records)
        }
    }

    private func appendHookLogs(_ records: [HookExecutionRecord]) {
        guard !records.isEmpty else { return }
        hookLogs = Array((hookLogs + records).suffix(200))
        HookStore.writeLogs(hookLogs)
    }

    /// 通知里只适合放一行短文本，这里把最终结果压成一行并截断。
    private static func singleLineSummary(_ text: String, limit: Int = 160) -> String {
        let oneLine = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty })
            ?? "任务已完成"
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(limit)) + "…"
    }

    // MARK: - 会话与上下文

    var sessionsRoot: String {
        (AppViewModel.applicationSupportRoot as NSString).appendingPathComponent("Hawk/Sessions")
    }

    private static var applicationSupportRoot: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.path
    }

    private static func loadSessions() -> [ConversationSession] {
        let root = (applicationSupportRoot as NSString).appendingPathComponent("Hawk/Sessions")
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root) else { return [] }

        var sessions: [ConversationSession] = []
        for name in names where name.hasSuffix(".json") {
            let path = (root as NSString).appendingPathComponent(name)
            guard let data = fm.contents(atPath: path),
                  let session = try? JSONDecoder().decode(ConversationSession.self, from: data) else { continue }
            sessions.append(session)
        }
        return sessions.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func writeSessionToDisk(_ value: ConversationSession) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: sessionsRoot, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(value) else { return }
        let path = (sessionsRoot as NSString).appendingPathComponent("\(value.id.uuidString).json")
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// 把当前会话写回磁盘。每轮结束后调用，退出 App 也不会丢聊天记录。
    /// - Parameter bumpTimestamp: 是否刷新 `updatedAt`。仅在会话内容变化时刷新；
    ///   纯切换/查看会话不应改变排序时间，避免点击就把会话置顶。
    func persistSession(bumpTimestamp: Bool = true) {
        session.items = transcript
        if bumpTimestamp { session.updatedAt = Date() }
        if session.workspacePath.isEmpty { session.workspacePath = workspacePath }
        if session.title == "新会话" {
            if let first = transcript.first(where: { $0.dialogueText != nil && isUserItem($0) }),
               let text = first.dialogueText {
                session.title = String(text.prefix(24))
            }
        }

        UserDefaults.standard.set(session.id.uuidString, forKey: Self.currentSessionKey)
        writeSessionToDisk(session)
    }

    private func isUserItem(_ item: TranscriptItem) -> Bool {
        if case .user(_) = item.kind { return true }
        return false
    }

    /// 已完成的历史轮次：只有拿到了结论的轮次才算，正在跑的这一轮不会进历史。
    private func completedTurns() -> [(user: String, assistant: String)] {
        var pairs: [(String, String)] = []
        var pendingUser: String?

        for item in transcript {
            switch item.kind {
            case .user(let text):
                pendingUser = text
            case .summary(let text), .error(let text):
                if let user = pendingUser {
                    pairs.append((user, text))
                    pendingUser = nil
                }
            default:
                break
            }
        }
        return pairs
    }

    /// 按「轮数上限 + 字符预算」裁剪后的上下文缓存池。
    var contextHistory: [ChatMessage] {
        var pairs = completedTurns()
        // 已被摘要折叠的更早轮次不再重复带入（它们已被压缩进 historySummary）。
        if session.summarizedTurnCount > 0 {
            pairs = Array(pairs.dropFirst(min(session.summarizedTurnCount, pairs.count)))
        }
        if contextTurnLimit > 0, pairs.count > contextTurnLimit {
            pairs = Array(pairs.suffix(contextTurnLimit))
        }

        var messages: [ChatMessage] = []
        for pair in pairs {
            messages.append(.user(pair.user))
            // 跳过形如工具调用的 JSON 历史：那是一次失败的调用尝试，不是有效答复，
            // 留在上下文里会让模型在后续问题上继续模仿同一条错误输出。
            if !pair.assistant.isEmpty, !Self.looksLikeToolCallJSON(pair.assistant) {
                messages.append(.assistant(pair.assistant))
            }
        }

        if autoTrimContext, contextCharBudget > 0 {
            while messages.count > 2, Self.characterCount(of: messages) > contextCharBudget {
                messages.removeFirst(min(2, messages.count))
            }
        }
        return messages
    }

    var contextUsage: ContextUsage {
        let all = completedTurns()
        let history = contextHistory
        let characters = Self.characterCount(of: history)

        return ContextUsage(
            totalTurns: all.count,
            activeTurns: history.filter { $0.role == "user" }.count,
            characters: characters,
            charBudget: max(contextCharBudget, 0),
            estimatedTokens: characters / 3,
            trimmedTurns: max(0, all.count - history.filter { $0.role == "user" }.count)
        )
    }

    private static func characterCount(of messages: [ChatMessage]) -> Int {
        messages.reduce(0) { $0 + $1.content.count }
    }

    /// 每轮拼给模型的各构件字符占用，供「上下文预算分配」展示。
    var contextBreakdown: ContextBreakdown {
        var breakdown = ContextBreakdown()
        breakdown.rules = loadRulesBlock().count
        breakdown.memory = loadMemoryBlock().count
        breakdown.skills = injectedSkills.reduce(0) {
            $0 + $1.id.count + $1.name.count + $1.summary.count
        }
        breakdown.summary = session.historySummary.count
        breakdown.history = Self.characterCount(of: contextHistory)
        breakdown.system = AgentEngine.systemPrompt.count
        return breakdown
    }

    // MARK: - 上下文压缩（摘要）

    /// 摘要压缩保留的最近轮数（与轮数上限一致，未设上限时取 6）。
    private var compactionWindowCount: Int {
        contextTurnLimit > 0 ? contextTurnLimit : 6
    }

    /// 任务开始前做一次摘要压缩：把「超出最近窗口、且尚未折叠」的更早历史交给模型压成滚动摘要。
    ///
    /// 只更新 `session.historySummary` / `summarizedTurnCount`，不改动原始 transcript，
    /// 因此历史记录仍可完整回溯。
    @discardableResult
    private func compactHistoryIfNeeded(client: LLMClient) async -> Bool {
        let pairs = completedTurns()
        let keepFrom = max(0, pairs.count - compactionWindowCount)
        guard keepFrom > session.summarizedTurnCount else { return false }

        let newlyFolded = Array(pairs[session.summarizedTurnCount..<keepFrom])
        guard !newlyFolded.isEmpty else { return false }

        let previousSummary = session.historySummary
        let transcriptText = newlyFolded
            .map { "用户：\($0.user)\n助手：\($0.assistant)" }
            .joined(separator: "\n\n")
        let prompt = """
        已有摘要（可能为空）：
        \(previousSummary.isEmpty ? "（无）" : previousSummary)

        新增历史对话：
        \(transcriptText)
        """

        let summary = await Task.detached(priority: .userInitiated) {
            await Self.runSummary(client: client, prompt: prompt)
        }.value
        guard !summary.isEmpty else { return false }

        session.historySummary = summary
        session.summarizedTurnCount = keepFrom
        persistSession()
        transcript.append(.notice("上下文压缩：已把较早的 \(newlyFolded.count) 轮对话折叠为滚动摘要"))
        touch()
        return true
    }

    private nonisolated static let compactionSystemPrompt = """
    你是上下文压缩器。把「已有摘要」与「新增历史对话」合并成一段更新后的滚动摘要，供后续多轮对话继续参考。
    要求：
    - 保留任务目标、已做出的决策与结论、涉及的文件路径与关键代码事实、未完成事项与待办。
    - 丢弃寒暄、重复与冗余细节。
    - 不要编造未出现的信息；不确定的内容不要写。
    - 只输出摘要正文，不要加标题、不要解释你的做法。
    """

    /// 在独立任务里跑一次摘要生成，避免阻塞主线程。
    private nonisolated static func runSummary(client: LLMClient, prompt: String) async -> String {
        var text = ""
        do {
            for try await delta in client.streamChat(
                messages: [.system(compactionSystemPrompt), .user(prompt)],
                tools: nil,
                toolChoice: .automatic
            ) {
                if case .text(let chunk) = delta { text += chunk }
            }
        } catch {
            return ""
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 组装本轮真正发给模型的历史与启动装载块；必要时先做摘要压缩。
    private func prepareContextForTurn(client: LLMClient) async -> (history: [ChatMessage], bootstrap: String) {
        if autoTrimContext {
            await compactHistoryIfNeeded(client: client)
        }
        let history = contextHistory
        currentTurnHistoryRoundCount = history.filter { $0.role == "user" }.count
        let bootstrap = buildBootstrap()
        return (history, bootstrap)
    }

    /// 清空当前会话的缓存池（聊天记录与执行日志一并清掉）。
    func clearContext() {
        guard !isRunning else { return }
        transcript = []
        session.items = []
        session.agents = []
        session.historySummary = ""
        session.summarizedTurnCount = 0
        session.title = "新会话"
        selectedAgentID = nil
        streamingItemID = nil
        stepIndex = 0
        statusMessage = "上下文已清空"
        runPhaseTitle = "等待开始"
        runPhaseDetail = "上下文缓存池已清空，可以开始新的任务。"
        persistSession()
        touch()
    }

    /// 归档当前会话并开启一个新的上下文。
    func startNewSession() {
        guard !isRunning else { return }

        // 当前会话还是空白时，点「+」不重复开新会话，直接复用，避免堆积空会话。
        if transcript.isEmpty {
            UserDefaults.standard.set(session.id.uuidString, forKey: Self.currentSessionKey)
            writeSessionToDisk(session)
            statusMessage = "新会话"
            touch()
            return
        }

        // 无论当前会话是否已有内容都先归档，保证切走后它仍留在会话列表里。
        persistSession(bumpTimestamp: false)
        archivedSessions.removeAll { $0.id == session.id }
        archivedSessions.insert(session, at: 0)
        writeSessionToDisk(session)

        session = ConversationSession(workspacePath: workspacePath)
        transcript = []
        currentTurnStart = 0
        selectedAgentID = nil
        UserDefaults.standard.set(session.id.uuidString, forKey: Self.currentSessionKey)
        streamingItemID = nil
        stepIndex = 0
        taskInput = ""
        authorizedItems = []
        pendingAttachments = []
        statusMessage = "新会话"
        runPhaseTitle = "等待开始"
        runPhaseDetail = workspacePath.isEmpty ? "选择工作区后，输入你的任务并发送。" : "准备就绪，随时可以发送新任务。"
        touch()
    }

    /// 把某个历史会话调回主界面继续（同时成为当前会话）。
    func loadSession(_ target: ConversationSession) {
        guard !isRunning else { return }
        guard target.id != session.id else { return }
        // 切换只是查看，不该刷新任何会话的排序时间。
        persistSession(bumpTimestamp: false)

        // 切换前把当前会话留在列表里——即使是空白会话也不丢弃，避免它「消失」。
        archivedSessions.removeAll { $0.id == target.id || $0.id == session.id }
        archivedSessions.insert(session, at: 0)

        session = target
        transcript = target.items
        currentTurnStart = transcript.count
        selectedAgentID = nil
        if !target.workspacePath.isEmpty { workspacePath = target.workspacePath }
        UserDefaults.standard.set(session.id.uuidString, forKey: Self.currentSessionKey)
        streamingItemID = nil
        stepIndex = 0
        taskInput = ""
        authorizedItems = []
        pendingAttachments = []
        runPhaseTitle = "等待开始"
        runPhaseDetail = target.items.isEmpty ? "这个会话还没有记录，直接发送任务即可。" : "已切回该会话，历史记录可继续回溯。"
        statusMessage = "已切换到「\(target.title)」"
        // 会话所属工作区可能不同，技能索引要跟着重新装载。
        refreshSkills()
        touch()
    }

    func deleteSession(_ target: ConversationSession) {
        guard !isRunning else { return }
        guard target.id != session.id else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除会话「\(target.title)」？"
        alert.informativeText = "删除后该会话的聊天记录和执行日志将被移除，且无法恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        archivedSessions.removeAll { $0.id == target.id }
        let path = (sessionsRoot as NSString).appendingPathComponent("\(target.id.uuidString).json")
        try? FileManager.default.removeItem(atPath: path)
        statusMessage = "已删除会话「\(target.title)」"
        touch()
    }

    /// 编辑某个会话下子 Agent 的配置（名称 / 描述 / 模型）。
    /// 当前会话与已归档会话都支持，改完各自落盘。
    func updateAgent(sessionID: UUID, agentID: UUID, name: String, role: String, model: String) {
        guard !isRunning else { return }

        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { return }
        let newRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let newModel = model.trimmingCharacters(in: .whitespacesAndNewlines)

        func apply(to agent: inout SessionAgent) {
            agent.name = newName
            agent.role = newRole
            agent.model = newModel
        }

        if sessionID == session.id, let index = session.agents.firstIndex(where: { $0.id == agentID }) {
            apply(to: &session.agents[index])
            persistSession(bumpTimestamp: false)
        } else if let sessionIndex = archivedSessions.firstIndex(where: { $0.id == sessionID }),
                  let agentIndex = archivedSessions[sessionIndex].agents.firstIndex(where: { $0.id == agentID }) {
            apply(to: &archivedSessions[sessionIndex].agents[agentIndex])
            writeSessionToDisk(archivedSessions[sessionIndex])
        } else {
            return
        }

        statusMessage = "已更新子 Agent「\(newName)」"
        touch()
    }

    /// 手动给当前会话添加一个子 Agent（用户从「+」菜单添加，属即时应答）。
    /// 只作用于当前会话：追加后立即出现在分屏与后续派活清单里。
    func createAgent(sessionID: UUID, name: String, role: String, model: String) {
        guard !isRunning, sessionID == session.id else { return }

        let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { return }
        guard !session.agents.contains(where: { $0.name == newName }) else {
            statusMessage = "已存在名为「\(newName)」的子 Agent"
            touch()
            return
        }

        let agent = SessionAgent(
            name: newName,
            role: role.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        session.agents.append(agent)
        selectedAgentID = agent.id
        persistSession()
        statusMessage = "已添加子 Agent「\(newName)」"
        touch()
    }

    /// 删除某个会话下的子 Agent（连同它的转录与上下文）。
    func deleteAgent(sessionID: UUID, agentID: UUID) {
        guard !isRunning else { return }

        let removedName: String
        if sessionID == session.id, let index = session.agents.firstIndex(where: { $0.id == agentID }) {
            removedName = session.agents[index].name
            session.agents.remove(at: index)
            if selectedAgentID == agentID { selectedAgentID = nil }
            persistSession(bumpTimestamp: false)
        } else if let sessionIndex = archivedSessions.firstIndex(where: { $0.id == sessionID }),
                  let agentIndex = archivedSessions[sessionIndex].agents.firstIndex(where: { $0.id == agentID }) {
            removedName = archivedSessions[sessionIndex].agents[agentIndex].name
            archivedSessions[sessionIndex].agents.remove(at: agentIndex)
            writeSessionToDisk(archivedSessions[sessionIndex])
        } else {
            return
        }

        statusMessage = "已删除子 Agent「\(removedName)」"
        touch()
    }

    func renameSession(_ target: ConversationSession) {
        guard !isRunning else { return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "重命名会话"
        alert.informativeText = "给这个会话设置一个更清晰的名称。"

        let field = TrailingCaretTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = target.title
        field.placeholderString = "输入会话名称"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if target.id == session.id {
            session.title = trimmed
            persistSession(bumpTimestamp: false)
        } else if let index = archivedSessions.firstIndex(where: { $0.id == target.id }) {
            archivedSessions[index].title = trimmed
            writeSessionToDisk(archivedSessions[index])
        }

        statusMessage = "已重命名为「\(trimmed)」"
        touch()
    }

    /// 当前会话 + 历史会话，供侧边栏与上下文面板展示。
    /// 统一按最近更新时间排序；切换会话不会刷新 `updatedAt`，所以点击不会把会话置顶。
    var allSessions: [ConversationSession] {
        ([session] + archivedSessions).sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    // MARK: - 会话启动装载（记忆 / 技能 / 上下文）

    /// 全局记忆文件：跨项目通用的长期偏好与约束。
    var globalMemoryPath: String {
        (AppViewModel.applicationSupportRoot as NSString).appendingPathComponent("Hawk/Memory.md")
    }

    /// 记忆候选位置：全局 + 项目内约定文件。只有真实存在的才会被装载。
    var memoryCandidates: [MemoryFile] {
        var items: [MemoryFile] = [MemoryFile(title: "全局记忆", path: globalMemoryPath)]

        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !workspace.isEmpty {
            items.append(MemoryFile(title: "项目记忆", path: (workspace as NSString).appendingPathComponent("AGENTS.md")))
            items.append(MemoryFile(title: "项目记忆", path: (workspace as NSString).appendingPathComponent(".hawk/memory.md")))
        }
        return items
    }

    /// 实际存在的记忆文件，装载与界面展示共用同一份判断。
    var loadedMemoryFiles: [MemoryFile] {
        memoryCandidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 单个记忆文件的字符上限，避免一个超大文件把上下文挤爆。
    private static let memoryFileCharLimit = 4000

    private func loadMemoryBlock() -> String {
        var blocks: [String] = []

        for item in loadedMemoryFiles {
            guard let text = try? String(contentsOfFile: item.path, encoding: .utf8) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let body = trimmed.count > Self.memoryFileCharLimit
                ? String(trimmed.prefix(Self.memoryFileCharLimit)) + "\n…（内容过长已截断）"
                : trimmed
            blocks.append("[\(item.title) · \(item.path)]\n\(body)")
        }
        return blocks.joined(separator: "\n\n")
    }

    /// 会话启动装载块只包含记忆。Skill 目录通过 `skill` 工具 schema 按需提供，正文由工具回传。
    private func buildBootstrap() -> String {
        var blocks: [String] = []

        // 规则优先级最高，放在最前：硬性约束，除非用户当前指令明确推翻。
        let rules = loadRulesBlock()
        if !rules.isEmpty {
            blocks.append("""
            [规则]
            以下是必须遵守的硬性约束，优先级高于记忆与技能；除非用户当前指令明确推翻。

            \(rules)
            """)
        }

        // 已有子 Agent 清单：每轮都注入，让 Manager 无需靠记忆就知道谁在待命、该把新活派给谁。
        if !session.agents.isEmpty {
            let lines = session.agents.map { agent -> String in
                let role = agent.role.isEmpty ? "（未指定职责）" : agent.role
                return "- \(agent.name)：\(role)（状态：\(agent.status.label)）"
            }
            blocks.append("""
            [已有子 Agent]
            本会话中你已创建以下子 Agent（各有独立上下文）。你可以用 assign_task 把活派给它们。
            新任务若属于它们的一线工作，就优先派发，不要自己动手做完；缺角色时再用 spawn_agent 新建。
            \(lines.joined(separator: "\n"))
            """)
        }

        // 本会话已授权路径（上传附件 / 手动授权落盘）：每轮注入，避免模型退化成相对路径或反复试探。
        let grants = authorizedPathsPromptBlock(session.authorizedPaths)
        if !grants.isEmpty { blocks.append(grants) }

        let memory = loadMemoryBlock()
        if !memory.isEmpty {
            blocks.append("""
            [记忆]
            以下是本项目 / 全局的长期约束与偏好，在不与用户当前指令冲突的前提下遵守。

            \(memory)
            """)
        }

        // 历史摘要：被压缩折叠的更早对话，保留关键事实与决策，避免裁剪后丢失上下文。
        let summary = session.historySummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            blocks.append("""
            [历史摘要]
            以下是本会话较早对话经压缩后的滚动摘要，用于在裁剪历史后仍保留关键事实与决策。

            \(summary)
            """)
        }

        return blocks.joined(separator: "\n\n")
    }

    /// 启动装载概览，供顶栏状态与上下文面板展示。
    var bootstrapSummary: String {
        let turns = currentTurnHistoryRoundCount ?? contextHistory.filter { $0.role == "user" }.count
        return "规则 \(loadedRuleFiles.count) 项 · 记忆 \(loadedMemoryFiles.count) 项 · 技能 \(injectedSkills.count) 个 · 上下文 \(turns) 轮"
    }

    /// 限制每轮向模型公开的 Skill 数量，避免工具 schema 过大。
    /// 被用户停用的 Skill 不参与注入，也不进入模型的路由候选集。
    private var injectedSkills: [RegisteredSkill] {
        Array(availableSkills.filter { isSkillEnabled($0) }.prefix(40))
    }

    private static func referencesPriorAnswer(_ task: String) -> Bool {
        let normalizedTask = task.lowercased().filter { !$0.isWhitespace }
        let references = [
            "上面的回答", "上面回答", "刚才的回答", "刚才那段", "刚才的内容",
            "前面的回答", "前面说的", "基于上一个回答", "上一条回答",
            "你刚刚说的", "前面那个", "上文", "刚才", "之前提到",
            "这个", "这段", "这句话", "它",
        ]
        return references.contains { normalizedTask.contains($0) }
    }

    /// 记录提供给模型的 Skill 工具目录；正文只有 skill(id) 成功时才进入对话。
    private func bootstrapLogNotice() -> String {
        var lines = ["会话启动装载：\(bootstrapSummary)"]
        lines.append("Skill 加载方式：模型先独立选择 ID，客户端校验并加载正文；不通过 read_file 加载")
        lines.append("历史上下文策略：\(currentTurnHistoryPolicy)")

        let rules = loadedRuleFiles
        if rules.isEmpty {
            lines.append("规则：无")
        } else {
            lines.append("规则（硬性约束，优先级最高）：")
            for rule in rules {
                lines.append("· [\(rule.scope)] \(rule.title)：\(rule.path)")
            }
        }

        let memories = loadedMemoryFiles
        if memories.isEmpty {
            lines.append("记忆：无")
        } else {
            lines.append("记忆：")
            for memory in memories {
                lines.append("· [\(memory.title)] \(memory.path)")
            }
        }

        lines.append("本轮提供给模型的 Skill 目录（命中以路由选择且客户端成功加载正文为准）：")
        if injectedSkills.isEmpty {
            lines.append("· 无（检查技能库目录与 {(workspace)/.hawk/skills}）")
        } else {
            for skill in injectedSkills {
                lines.append("· ID=\(skill.id)；[\(skill.source)] \(skill.name)：\(skill.summary)")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// 为本轮已注册的 Skill 提供辅助文件读取权限；正文由 skill 工具加载。
    private var skillReadableRoots: [String] {
        var roots = [resolvedSkillsLibraryPath]
        roots.append(contentsOf: customSkillPaths)
        return roots.filter { FileManager.default.fileExists(atPath: $0) }
    }

    private static let memoryTemplate = """
    # Hawk 全局记忆

    这里写跨项目通用的长期约束与偏好，每次任务启动都会自动装载。例如：

    - 回复与代码注释统一使用中文。
    - 改文件前必须先读原文，不要凭猜测修改。
    - 技术方案优先本地可运行、零额外依赖。
    """

    /// 打开全局记忆文件；不存在时先落一份模板，方便直接填写。
    func openGlobalMemory() {
        let path = globalMemoryPath
        let fm = FileManager.default

        if !fm.fileExists(atPath: path) {
            try? fm.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try? Self.memoryTemplate.write(toFile: path, atomically: true, encoding: .utf8)
        }

        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        statusMessage = "已打开全局记忆文件"
    }

    /// 在 Finder 中定位某个记忆文件。
    func revealMemory(_ file: MemoryFile) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
    }

    // MARK: - 规则（Rules）

    /// 规则列表刷新令牌：文件系统变化不触发 Observation，增删后手动 +1 让界面重算候选。
    var rulesRevision = 0

    /// 全局规则文件：跨项目通用的硬性约束。
    var globalRulesPath: String {
        (AppViewModel.applicationSupportRoot as NSString).appendingPathComponent("Hawk/Rules.md")
    }

    /// 项目规则目录：{项目}/.hawk/rules。未选择工作区时为空。
    var projectRulesDir: String {
        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else { return "" }
        return (workspace as NSString).appendingPathComponent(".hawk/rules")
    }

    /// 项目名（工作区末级目录名）；未选择工作区时为空。
    var projectName: String {
        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return workspace.isEmpty ? "" : (workspace as NSString).lastPathComponent
    }

    /// 全局规则占位（文件可能尚未创建）。
    var globalRuleFile: RuleFile {
        RuleFile(title: "全局规则", scope: "全局", path: globalRulesPath)
    }

    /// 项目规则文件：一个项目可放多份，按文件名排序。
    var projectRuleFiles: [RuleFile] {
        let dir = projectRulesDir
        guard !dir.isEmpty else { return [] }
        let name = projectName
        let mdFiles = (try? FileManager.default.contentsOfDirectory(atPath: dir))?
            .filter { $0.lowercased().hasSuffix(".md") }
            .sorted() ?? []
        return mdFiles.map { file in
            RuleFile(
                title: (file as NSString).deletingPathExtension,
                scope: name,
                path: (dir as NSString).appendingPathComponent(file)
            )
        }
    }

    /// 规则候选位置：全局 `Rules.md` + 项目内 `.hawk/rules/*.md`。
    ///
    /// 与记忆（一个项目一份）不同，规则允许一个项目放多份文件，方便按主题拆分。
    var ruleCandidates: [RuleFile] {
        _ = rulesRevision
        return [globalRuleFile] + projectRuleFiles
    }

    /// 实际生效的规则文件：文件存在且未被停用。
    var loadedRuleFiles: [RuleFile] {
        _ = rulesRevision
        return ruleCandidates.filter {
            !disabledRulePaths.contains($0.path) && FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// 单个规则文件的字符上限，避免一份超大规则挤爆上下文。
    private static let ruleFileCharLimit = 4000

    // MARK: 解析 / 组装

    /// 解析规则文件：可选 YAML frontmatter 只取 `description`，其余为正文。
    static func parseRule(_ text: String) -> RuleMeta {
        var meta = RuleMeta()
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var body = normalized

        if normalized.hasPrefix("---\n") {
            let after = normalized.dropFirst(4)
            if let end = after.range(of: "\n---") {
                let front = after[..<end.lowerBound]
                body = String(after[end.upperBound...])
                for line in front.split(separator: "\n", omittingEmptySubsequences: true) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard let colon = trimmed.firstIndex(of: ":") else { continue }
                    let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if key == "description" || key == "描述" {
                        meta.description = Self.unquote(value)
                    }
                }
            }
        }

        meta.body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return meta
    }

    /// 组装规则文件：有描述时写 frontmatter，正文置于其后。
    static func composeRule(description: String, body: String) -> String {
        let desc = description
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        let content = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !desc.isEmpty else { return content.isEmpty ? "" : content + "\n" }
        return "---\ndescription: \(desc)\n---\n\n\(content)\n"
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2, let first = value.first, let last = value.last else { return value }
        if (first == "\"" && last == "\"") || (first == "'" && last == "'") {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    /// 读取并解析某条规则文件（不存在时返回空元数据）。
    func ruleMeta(for file: RuleFile) -> RuleMeta {
        guard let text = try? String(contentsOfFile: file.path, encoding: .utf8) else { return RuleMeta() }
        return Self.parseRule(text)
    }

    /// 拼接全部已启用规则的正文。
    private func loadRulesBlock() -> String {
        var blocks: [String] = []
        for item in loadedRuleFiles {
            guard let text = try? String(contentsOfFile: item.path, encoding: .utf8) else { continue }
            // frontmatter 只用于界面展示描述，不注入模型。
            let body = Self.parseRule(text).body
            guard !body.isEmpty else { continue }

            let clipped = body.count > Self.ruleFileCharLimit
                ? String(body.prefix(Self.ruleFileCharLimit)) + "\n…（内容过长已截断）"
                : body
            blocks.append("[\(item.title) · \(item.scope)]\n\(clipped)")
        }
        return blocks.joined(separator: "\n\n")
    }

    // MARK: 增删改

    /// 保存规则（新建或编辑）：写入 frontmatter + 正文，并自动启用。
    @discardableResult
    func saveRule(_ file: RuleFile, description: String, body: String) -> Bool {
        let dir = (file.path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try Self.composeRule(description: description, body: body)
                .write(toFile: file.path, atomically: true, encoding: .utf8)
            disabledRulePaths.removeAll { $0 == file.path }
            saveSettings()
            rulesRevision &+= 1
            touch()
            statusMessage = "已保存规则：\(file.title)"
            return true
        } catch {
            statusMessage = "保存规则失败：\(error.localizedDescription)"
            return false
        }
    }

    /// 新建规则：全局只有唯一文件；项目内按名称生成不重名文件。
    @discardableResult
    func createRule(scope: RuleScope, name: String, description: String, body: String) -> RuleFile? {
        let file: RuleFile
        switch scope {
        case .global:
            file = globalRuleFile
        case .project:
            let dir = projectRulesDir
            guard !dir.isEmpty else {
                statusMessage = "请先选择工作区，再新建项目规则"
                return nil
            }
            let fileName = Self.uniqueRuleFileName(slug: Self.ruleSlug(name), in: dir)
            file = RuleFile(
                title: (fileName as NSString).deletingPathExtension,
                scope: projectName,
                path: (dir as NSString).appendingPathComponent(fileName)
            )
        }
        return saveRule(file, description: description, body: body) ? file : nil
    }

    /// 删除规则文件，并解除停用记录。全局规则为内置唯一文件，不可删除。
    func deleteRule(_ file: RuleFile) {
        guard !file.isGlobal else {
            statusMessage = "全局规则不可删除"
            return
        }
        try? FileManager.default.removeItem(atPath: file.path)
        disabledRulePaths.removeAll { $0 == file.path }
        saveSettings()
        rulesRevision &+= 1
        touch()
        statusMessage = "已删除规则：\(file.title)"
    }

    /// 把标题转成安全的文件名片段（保留字母 / 数字，其余折叠成 `-`）。
    private static func ruleSlug(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "rule" }
        var out = ""
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else if !out.hasSuffix("-") {
                out.append("-")
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return out.isEmpty ? "rule" : out
    }

    /// 在目录内生成不重名的 `.md` 文件名。
    private static func uniqueRuleFileName(slug: String, in dir: String) -> String {
        var candidate = "\(slug).md"
        var index = 2
        while FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(candidate)) {
            candidate = "\(slug)-\(index).md"
            index += 1
        }
        return candidate
    }

    /// 启停某条规则（同步落盘到设置）。
    func setRuleEnabled(_ file: RuleFile, enabled: Bool) {
        if enabled {
            disabledRulePaths.removeAll { $0 == file.path }
        } else if !disabledRulePaths.contains(file.path) {
            disabledRulePaths.append(file.path)
        }
        saveSettings()
        touch()
    }

    private static let ruleTemplate = """
    # Hawk 全局规则

    这里写跨项目通用的硬性约束，每次任务启动都会常驻注入，优先级高于记忆与技能。例如：

    - 回复与代码注释统一使用中文。
    - 改文件前必须先读原文，不要凭猜测修改。
    - 禁止执行任何删除类命令（rm / rmdir 等）。
    """

    /// 新建规则时的正文模板。
    static let ruleBodyTemplate = """
    # 规则标题

    - 第一条硬性约束。
    - 第二条硬性约束。
    """

    /// 打开全局规则文件；不存在时先落一份模板，方便直接填写。
    func openGlobalRules() {
        let path = globalRulesPath
        let fm = FileManager.default

        if !fm.fileExists(atPath: path) {
            try? fm.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try? Self.ruleTemplate.write(toFile: path, atomically: true, encoding: .utf8)
        }

        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        statusMessage = "已打开全局规则文件"
    }

    /// 在 Finder 中定位某个规则文件。
    func revealRule(_ file: RuleFile) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
    }

    // MARK: - 工作区与模型

    func chooseWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择 Agent 可以读写的项目目录"
        if !workspacePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: workspacePath)
        }
        if panel.runModal() == .OK, let url = panel.url {
            workspacePath = url.path
            statusMessage = "工作区：\(url.lastPathComponent)"
            runPhaseDetail = "当前工作区：\(url.lastPathComponent)"
            refreshSkills()
            reloadHooks()
        }
    }

    func chooseAttachments() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "添加"
        panel.message = "图片会直接内联给模型；其他文件将以路径授权方式附加。"
        if !workspacePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: workspacePath)
        }
        if panel.runModal() == .OK {
            attach(urls: panel.urls)
        }
    }

    /// 按文件模态分流附件：
    /// - 模型声明支持、且协议可内联的（当前为图片）→ 直接内联进上下文；
    /// - 其余（含模型不支持的模态）→ 退回「路径授权」，避免模型去硬读二进制而瞎猜。
    func attach(urls: [URL]) {
        var inline: [ChatAttachment] = []
        var fallbackPaths: [URL] = []
        var oversizedImageCount = 0
        var unsupportedImageCount = 0
        let imageSupported = supportsInline(.image)

        for url in urls {
            let kind = AttachmentKind.classify(url: url)
            if kind == .image {
                guard imageSupported else {
                    unsupportedImageCount += 1
                    fallbackPaths.append(url)
                    continue
                }
                if let attachment = makeImageAttachment(url: url) {
                    inline.append(attachment)
                    continue
                }
                oversizedImageCount += 1
            }
            fallbackPaths.append(url)
        }

        if !inline.isEmpty {
            pendingAttachments.append(contentsOf: inline)
        }
        if !fallbackPaths.isEmpty {
            addAuthorizedURLs(fallbackPaths)
            // 记录原始上传路径，供对话气泡如实回显（区别于自动扩展出的父目录授权）。
            for url in fallbackPaths {
                let path = SafetyGuard.normalize(url.path)
                guard !path.isEmpty, !pendingUploadedPaths.contains(path) else { continue }
                pendingUploadedPaths.append(path)
            }
        }

        if unsupportedImageCount > 0 {
            statusMessage = "当前模型未声明图片输入能力，\(unsupportedImageCount) 张图片改为路径授权"
        } else if oversizedImageCount > 0 {
            statusMessage = "\(oversizedImageCount) 张图片超出内联大小限制，已改为路径授权"
        } else if !inline.isEmpty {
            statusMessage = "已添加 \(inline.count) 张图片（将内联给模型）"
        }
    }

    /// 把上传的路径转成纯展示的附件 chip：只用于气泡回显，不随请求内联；
    /// 路径权限本身通过会话授权 + 提示词注入生效。
    private static func pathChip(_ path: String) -> ChatAttachment {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        return ChatAttachment(
            kind: .other,
            mimeType: (exists && isDirectory.boolValue) ? "inode/directory" : "application/octet-stream",
            name: path,
            data: nil,
            thumbnail: nil
        )
    }

    func removePendingAttachment(_ id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
        statusMessage = pendingAttachments.isEmpty ? "已移除附件" : "已附加 \(pendingAttachments.count) 个内联附件"
    }

    /// 从剪贴板读取图片并内联；没有图片或模型不支持时给出提示。
    @discardableResult
    func attachFromPasteboard() -> Bool {
        guard let image = NSImage(pasteboard: NSPasteboard.general),
              let png = Self.pngData(from: image) else {
            statusMessage = "剪贴板里没有可用图片"
            return false
        }
        return addImageAttachment(png: png, name: "粘贴的图片.png")
    }

    /// 统一入口：把一份 PNG 字节转成内联附件（含缩略图）。模型不支持图片时直接拒绝。
    @discardableResult
    private func addImageAttachment(png: Data, name: String) -> Bool {
        guard supportsInline(.image) else {
            statusMessage = "当前模型未声明图片输入能力，已忽略该图片"
            return false
        }
        pendingAttachments.append(
            ChatAttachment(
                kind: .image,
                mimeType: "image/png",
                name: name,
                data: png.base64EncodedString(),
                thumbnail: Self.thumbnailBase64(from: png, type: .png)
            )
        )
        statusMessage = "已添加图片（将内联给模型）"
        return true
    }

    /// 把任意位图统一转成 PNG 字节，便于内联与生成缩略图。
    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// 当前模型是否声明支持某模态输入。未拉取到模型信息时对图片保持乐观，
    /// 其余模态一律按不支持处理，避免把二进制硬塞给纯文本模型。
    func supportsInline(_ kind: AttachmentKind) -> Bool {
        guard let remote = availableModels.first(where: { $0.id == resolvedModel }) else {
            return kind == .image
        }
        return remote.supports(kind)
    }

    /// 单张内联附件的字节上限：超过则退回路径授权，避免请求体过大。
    private static let maxInlineAttachmentBytes = 8 * 1024 * 1024

    private func makeImageAttachment(url: URL) -> ChatAttachment? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              data.count <= Self.maxInlineAttachmentBytes else {
            return nil
        }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        return ChatAttachment(
            kind: .image,
            mimeType: mime,
            name: url.lastPathComponent,
            data: data.base64EncodedString(),
            thumbnail: type.flatMap { Self.thumbnailBase64(from: data, type: $0) }
        )
    }

    /// 生成展示用缩略图（最长边 240pt 的 JPEG）。失败返回 nil，展示时退化为文件名 chip。
    private static func thumbnailBase64(from data: Data, type: UTType) -> String? {
        guard type.conforms(to: .image), let image = NSImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let maxEdge: CGFloat = 240
        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = NSSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let thumbnail = NSImage(size: target)
        thumbnail.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target))
        thumbnail.unlockFocus()
        guard let tiff = thumbnail.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }

    func removeAuthorizedItem(id: String) {
        authorizedItems.removeAll { $0.id == id }
        // 用户显式移除附件时，一并撤销会话级授权，避免权限残留到后续轮次。
        session.authorizedPaths.removeAll { $0.id == id }
        // 同一路径若还在本轮待发送列表里，也一并移除，免得气泡仍回显已撤销的项。
        pendingUploadedPaths.removeAll { $0 == id }
        persistSession()
        statusMessage = authorizedItems.isEmpty ? "已移除附件" : "已授权 \(authorizedItems.count) 个附件路径"
    }

    func refreshSkills() {
        guard !isRefreshingSkills else { return }
        isRefreshingSkills = true

        let discovered = scanSkills()
        availableSkills = discovered.sorted {
            if $0.source == $1.source {
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            return $0.source.localizedStandardCompare($1.source) == .orderedAscending
        }
        isRefreshingSkills = false

        logSkillScan()
    }

    /// 某个 Skill 当前是否启用（不在停用清单里即为启用）。
    func isSkillEnabled(_ skill: RegisteredSkill) -> Bool {
        !disabledSkillPaths.contains(skill.path)
    }

    /// 启停某个 Skill（同步落盘到设置）。停用后该 Skill 不再注入给模型。
    func setSkillEnabled(_ skill: RegisteredSkill, enabled: Bool) {
        if enabled {
            disabledSkillPaths.removeAll { $0 == skill.path }
        } else if !disabledSkillPaths.contains(skill.path) {
            disabledSkillPaths.append(skill.path)
        }
        saveSettings()
        touch()
    }

    /// 技能「遍历」打点：把本次扫描命中的技能（来源 / 名称 / 路径）记录到运行日志。
    /// 只在结果发生变化时打点，避免反复触发刷新时刷屏。
    private func logSkillScan() {
        let signature = availableSkills
            .map { "\($0.source)|\($0.name)|\($0.path)" }
            .joined(separator: "\n")
        guard signature != lastSkillScanSignature else { return }
        lastSkillScanSignature = signature

        let roots = defaultSkillRoots()
            .map { "\($0.1)：\($0.0)" }
            .joined(separator: "；")
        let custom = customSkillPaths.isEmpty ? "" : "\n自定义引用：\(customSkillPaths.joined(separator: "；"))"

        guard !availableSkills.isEmpty else {
            transcript.append(.notice("技能扫描：未发现任何 Skill。扫描目录 → \(roots)\(custom)"))
            touch()
            return
        }

        var lines = ["技能扫描：发现 \(availableSkills.count) 个 Skill",
                     "扫描目录 → \(roots)\(custom)"]
        for skill in availableSkills {
            lines.append("· [\(skill.source)] \(skill.name) → \(skill.path)")
        }
        transcript.append(.notice(lines.joined(separator: "\n")))
        touch()
    }

    func chooseCustomSkill() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "添加"
        panel.message = "选择 skill 文件夹或 SKILL.md 文件，加入当前客户端的技能列表。"
        if panel.runModal() == .OK {
            for url in panel.urls {
                let normalized = normalizedSkillPath(from: url)
                if !customSkillPaths.contains(normalized) {
                    customSkillPaths.append(normalized)
                }
            }
            customSkillPaths.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            refreshSkills()
        }
    }

    /// 客户端技能库默认位置：上传的 Skill 会被复制到这里，不再依赖原始路径。
    var defaultSkillsLibraryPath: String {
        (AppViewModel.applicationSupportRoot as NSString).appendingPathComponent("Hawk/Skills")
    }

    /// 实际生效的技能上传目录。留空则用默认位置，否则用用户指定路径（支持 ~ 展开）。
    var resolvedSkillsLibraryPath: String {
        let trimmed = skillsLibraryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultSkillsLibraryPath }
        return (trimmed as NSString).expandingTildeInPath
    }

    /// 项目内技能目录：`{workspace}/.hawk/skills`，随项目一起版本管理。
    var projectSkillsPath: String? {
        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else { return nil }
        return (workspace as NSString).appendingPathComponent(".hawk/skills")
    }

    func useProjectSkillsLibrary() {
        guard let project = projectSkillsPath else {
            presentAlert(title: "还没有选择工作区", message: "先选择工作区，才能把技能目录指到项目内。")
            return
        }
        skillsLibraryPath = project
        try? FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        refreshSkills()
        statusMessage = "技能目录已指向项目内：\(project)"
    }

    func useDefaultSkillsLibrary() {
        skillsLibraryPath = ""
        refreshSkills()
        statusMessage = "技能目录已恢复为默认位置"
    }

    func chooseSkillsLibrary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择 Skill 上传目录，上传与更新的技能都会放到这里。"
        panel.directoryURL = URL(fileURLWithPath: (resolvedSkillsLibraryPath as NSString).deletingLastPathComponent)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        skillsLibraryPath = url.path
        refreshSkills()
        statusMessage = "技能目录已设置为：\(url.path)"
    }

    func revealSkillsLibrary() {
        let path = resolvedSkillsLibraryPath
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// 在访达中定位某个 Skill 所在目录。Skill 可能来自「技能库」或「项目」根，
    /// 直接定位到 Skill 自身目录，才能与面板中展示的条目保持一致。
    func revealSkill(_ skill: RegisteredSkill) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.path)])
    }

    func uploadSkills() {
        importSkills(
            into: resolvedSkillsLibraryPath,
            prompt: "上传",
            statusPrefix: "Skill 上传完成"
        )
    }

    func uploadSkillsToWorkspace() {
        guard let projectRoot = prepareProjectSkillsDirectory() else { return }
        skillsLibraryPath = projectRoot
        importSkills(
            into: projectRoot,
            prompt: "挂载",
            statusPrefix: "已挂到当前工作空间"
        )
    }

    private func prepareProjectSkillsDirectory() -> String? {
        guard let project = projectSkillsPath else {
            presentAlert(title: "还没有选择工作区", message: "先选择工作区，才能把 Skill 挂到当前工作空间。")
            return nil
        }

        do {
            try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
            return project
        } catch {
            presentAlert(title: "无法创建项目 Skill 目录", message: error.localizedDescription)
            return nil
        }
    }

    /// 上传 Skill 到指定目录。同名技能会被直接更新，方便迭代。
    private func importSkills(
        into root: String,
        prompt: String,
        statusPrefix: String
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = prompt
        panel.message = "选择 skill 文件夹（需含 SKILL.md）或 SKILL.md / .md 文件；会复制到目标目录，同名会被更新。"
        guard panel.runModal() == .OK else { return }

        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        } catch {
            presentAlert(title: "无法创建技能目录", message: error.localizedDescription)
            return
        }

        var created: [String] = []
        var updated: [String] = []
        var failures: [String] = []

        for url in panel.urls {
            let name = skillName(for: url)
            let destination = (root as NSString).appendingPathComponent(name)
            let existed = fm.fileExists(atPath: destination)
            do {
                if existed { try fm.removeItem(atPath: destination) }
                try copySkill(from: url, to: destination)
                if existed { updated.append(name) } else { created.append(name) }
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        refreshSkills()

        if created.isEmpty && updated.isEmpty {
            let detail = failures.isEmpty ? "没有可上传的内容。" : failures.joined(separator: "\n")
            presentAlert(title: "上传未完成", message: detail)
            return
        }

        var parts: [String] = []
        if !created.isEmpty { parts.append("新增 \(created.count) 个：\(created.joined(separator: "、"))") }
        if !updated.isEmpty { parts.append("更新 \(updated.count) 个：\(updated.joined(separator: "、"))") }
        statusMessage = statusPrefix + " · " + parts.joined(separator: "；")

        if !failures.isEmpty {
            presentAlert(
                title: "部分内容未上传",
                message: parts.joined(separator: "\n") + "\n\n失败：\n" + failures.joined(separator: "\n")
            )
        }
    }

    /// 目录用目录名；SKILL.md 用所在目录名；其他 .md 用文件名。
    private func skillName(for url: URL) -> String {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        if exists, isDirectory.boolValue { return url.lastPathComponent }

        let base = url.deletingPathExtension().lastPathComponent
        if base.uppercased() == "SKILL" {
            let parent = url.deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? "Skill" : parent
        }
        return base.isEmpty ? "Skill" : base
    }

    private func copySkill(from url: URL, to destination: String) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDirectory)

        if exists, isDirectory.boolValue {
            let skillFile = (url.path as NSString).appendingPathComponent("SKILL.md")
            guard fm.fileExists(atPath: skillFile) else {
                throw NSError(
                    domain: "Hawk",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "文件夹里没有 SKILL.md"]
                )
            }
            try fm.copyItem(at: url, to: URL(fileURLWithPath: destination))
            return
        }

        try fm.createDirectory(atPath: destination, withIntermediateDirectories: true)
        try fm.copyItem(at: url, to: URL(fileURLWithPath: (destination as NSString).appendingPathComponent("SKILL.md")))
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        let matched = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matched.isEmpty else { return false }

        for provider in matched {
            provider.loadObject(ofClass: NSURL.self) { [weak self] item, _ in
                guard let self else { return }
                guard let fileURL = item as? URL, fileURL.isFileURL else { return }
                Task { @MainActor in
                    self.attach(urls: [fileURL])
                }
            }
        }
        return true
    }

    var fileAccessSummary: String {
        guard !authorizedItems.isEmpty else { return "未附加额外文件" }
        return "已附加 \(authorizedItems.count) 个路径"
    }

    var skillsSummary: String {
        availableSkills.isEmpty ? "未发现 Skill" : "已发现 \(availableSkills.count) 个 Skill"
    }

    var skillMountStatuses: [SkillMountStatus] {
        var statuses: [SkillMountStatus] = []
        var seen = Set<String>()

        for (path, source) in defaultSkillRoots() {
            appendSkillMountStatus(
                path: path,
                source: source,
                title: source == "技能库" ? "当前上传目录" : source,
                into: &statuses,
                seen: &seen
            )
        }

        for path in customSkillPaths {
            appendSkillMountStatus(
                path: path,
                source: "自定义引用",
                title: "自定义引用",
                into: &statuses,
                seen: &seen
            )
        }

        return statuses.sorted { lhs, rhs in
            if lhs.isWorkspaceScoped != rhs.isWorkspaceScoped {
                return lhs.isWorkspaceScoped && !rhs.isWorkspaceScoped
            }
            if lhs.isCurrentUploadTarget != rhs.isCurrentUploadTarget {
                return lhs.isCurrentUploadTarget && !rhs.isCurrentUploadTarget
            }
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }

    var workspaceMountedSkillCount: Int {
        skillMountStatuses
            .filter(\.isWorkspaceScoped)
            .reduce(0) { $0 + $1.count }
    }

    var currentUploadTargetSkillCount: Int {
        skillMountStatuses.first(where: \.isCurrentUploadTarget)?.count ?? 0
    }

    private func appendSkillMountStatus(
        path: String,
        source: String,
        title: String,
        into statuses: inout [SkillMountStatus],
        seen: inout Set<String>
    ) {
        let normalized = SafetyGuard.normalize(path)
        guard !normalized.isEmpty, seen.insert(normalized).inserted else { return }

        let count = discoverSkills(in: path, source: source).count
        let workspaceScoped = isWorkspaceScopedSkillPath(normalized)
        let currentUploadTarget = normalized == SafetyGuard.normalize(resolvedSkillsLibraryPath)

        let exists = FileManager.default.fileExists(atPath: path)
        guard exists || count > 0 || currentUploadTarget || workspaceScoped else { return }

        statuses.append(
            SkillMountStatus(
                title: title,
                source: source,
                path: path,
                count: count,
                isWorkspaceScoped: workspaceScoped,
                isCurrentUploadTarget: currentUploadTarget
            )
        )
    }

    private func isWorkspaceScopedSkillPath(_ normalizedPath: String) -> Bool {
        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else { return false }
        let normalizedWorkspace = SafetyGuard.normalize(workspace)
        return normalizedPath == normalizedWorkspace || normalizedPath.hasPrefix(normalizedWorkspace + "/")
    }

    private func normalizedSkillPath(from url: URL) -> String {
        let path = url.path
        if url.lastPathComponent == "SKILL.md" {
            return (path as NSString).deletingLastPathComponent
        }
        return path
    }

    private func buildTaskForModel(_ task: String) -> String {
        guard !userTaskAuthorizedItems.isEmpty else { return task }

        let lines = userTaskAuthorizedItems.map { item in
            let kind = item.isDirectory ? "目录（可读写，可在其中新建文件）" : "文件"
            return "- \(kind)：\(item.path)"
        }.joined(separator: "\n")

        return """
        \(task)

        [用户指定的目标路径，已授权可直接读写]
        \(lines)

        使用要求：
        - 上面这些绝对路径就是用户指定的工作位置，必须原样使用，不要改写、不要省略目录部分。
        - 需要在目录里新建或修改文件时，直接用「目录路径 + 文件名」拼出的绝对路径，不要退化成相对 workspace 的路径。
        - 只有上面这些路径与当前 workspace 可以直接访问；确实需要别的绝对路径时，先发起工具调用，客户端会在权限不足时申请授权并自动续跑。
        """
    }

    /// 把用户选择的路径加入授权列表。
    ///
    /// 附件是单个文件时，会把「文件所在目录」一并授权：模型改这个文件、
    /// 或在它旁边新建文件都属于同一个工作位置，否则第一步就会因权限被拒。
    private func expandForAuthorization(_ path: String) -> [AuthorizedItem] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: path, isDirectory: &isDirectory)
        let isDir = exists && isDirectory.boolValue

        var items = [AuthorizedItem(path: path, isDirectory: isDir)]

        // 路径还不存在（例如要新建的文件）时，按目录处理它的父级。
        if !exists || !isDir {
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty, parent != "/" {
                items.append(AuthorizedItem(path: parent, isDirectory: true))
            }
        }
        return items
    }

    private func addAuthorizedURLs(_ urls: [URL]) {
        var merged = authorizedItems
        var granted = session.authorizedPaths

        for url in urls {
            let path = SafetyGuard.normalize(url.path)
            guard !path.isEmpty, path != "." else { continue }

            for item in expandForAuthorization(path) {
                merged.append(item)
                granted.append(item)
            }
        }

        authorizedItems = AppViewModel.dedupeAuthorized(merged)
        // 上传/选择的路径同时落入会话级授权并落盘：跨轮次、跨子 Agent 长期有效。
        session.authorizedPaths = AppViewModel.dedupeAuthorized(granted)
        persistSession()
        statusMessage = authorizedItems.isEmpty ? "未附加额外文件" : "已授权 \(authorizedItems.count) 个附件路径"
    }

    private func addRuntimeAuthorizedURLs(_ urls: [URL]) {
        var merged = activeAuthorizedItems
        var granted = session.authorizedPaths

        for url in urls {
            let path = SafetyGuard.normalize(url.path)
            guard !path.isEmpty, path != "." else { continue }

            for item in expandForAuthorization(path) {
                merged.append(item)
                granted.append(item)
            }
        }

        activeAuthorizedItems = AppViewModel.dedupeAuthorized(merged)
        // 「继续授权」同样落盘到会话，避免下一轮、以及后续子 Agent 再次被拦。
        session.authorizedPaths = AppViewModel.dedupeAuthorized(granted)
        persistSession()
    }

    /// 按路径去重（同一路径保留目录形态优先）并稳定排序，用于会话级授权累加。
    private static func dedupeAuthorized(_ items: [AuthorizedItem]) -> [AuthorizedItem] {
        var byPath: [String: AuthorizedItem] = [:]
        for item in items {
            if let existing = byPath[item.path], existing.isDirectory {
                continue
            }
            byPath[item.path] = item
        }
        return byPath.values.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// 供提示词注入的「本会话已授权路径」段落；无授权时返回空串。
    private func authorizedPathsPromptBlock(_ items: [AuthorizedItem]) -> String {
        guard !items.isEmpty else { return "" }
        let lines = items.map { item -> String in
            let kind = item.isDirectory ? "目录（可读写，可在其中新建文件）" : "文件"
            return "- \(kind)：\(item.path)"
        }.joined(separator: "\n")
        return """
        [本会话已授权路径，可直接读写]
        \(lines)
        这些绝对路径是用户在本会话中授权过的位置，必须原样使用，不要改写、不要省略目录部分；需要在其下新建或修改文件时，直接用「目录路径 + 文件名」拼出的绝对路径。
        """
    }

    private func scanSkills() -> [RegisteredSkill] {
        let roots = defaultSkillRoots()
        var discovered: [RegisteredSkill] = []
        for (path, source) in roots {
            discovered.append(contentsOf: discoverSkills(in: path, source: source))
        }
        for path in customSkillPaths {
            discovered.append(contentsOf: discoverSkills(in: path, source: "自定义"))
        }

        var seenPaths = Set<String>()
        let uniqueSkills = discovered.filter {
            seenPaths.insert(URL(fileURLWithPath: $0.path).standardizedFileURL.path).inserted
        }
        let countsByID = Dictionary(grouping: uniqueSkills, by: \.id).mapValues(\.count)
        var usedIDs = Set<String>()

        return uniqueSkills.map { skill in
            var id = skill.id
            if (countsByID[skill.id] ?? 0) > 1 {
                id += "-\(Self.skillPathSuffix(skill.path))"
            }
            var uniqueID = id
            var duplicateIndex = 2
            while usedIDs.contains(uniqueID) {
                uniqueID = "\(id)-\(duplicateIndex)"
                duplicateIndex += 1
            }
            usedIDs.insert(uniqueID)

            guard uniqueID != skill.id else { return skill }
            return RegisteredSkill(
                id: uniqueID,
                name: skill.name,
                path: skill.path,
                source: skill.source,
                summary: skill.summary,
                content: skill.content,
                instructions: skill.instructions,
                supportingFiles: skill.supportingFiles
            )
        }
    }

    private static func skillPathSuffix(_ path: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in URL(fileURLWithPath: path).standardizedFileURL.path.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16).suffix(8).description
    }

    private func defaultSkillRoots() -> [(String, String)] {
        // 客户端只承认自己的技能库目录（用户可指定）与当前工作区内的项目技能目录，
        // 不再依赖任何外部应用（如 Trae）的固定安装路径。
        var roots: [(String, String)] = [
            (resolvedSkillsLibraryPath, "技能库"),
        ]

        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !workspace.isEmpty {
            roots.append(((workspace as NSString).appendingPathComponent(".hawk/skills"), "项目"))
        }
        return roots
    }

    private func discoverSkills(in root: String, source: String) -> [RegisteredSkill] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else { return [] }

        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        var candidates: [String] = []
        if fm.fileExists(atPath: rootURL.appendingPathComponent("SKILL.md").path) {
            candidates.append(rootURL.path)
        }

        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true {
                    if values?.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                if values?.isDirectory == true {
                    if fm.fileExists(atPath: url.appendingPathComponent("SKILL.md").path) {
                        candidates.append(url.path)
                    }
                }
            }
        }

        return candidates.sorted().compactMap { loadSkill(at: $0, source: source) }
    }

    private func loadSkill(at directoryPath: String, source: String) -> RegisteredSkill? {
        let filePath = (directoryPath as NSString).appendingPathComponent("SKILL.md")
        guard let content = try? String(contentsOfFile: filePath, encoding: .utf8) else { return nil }

        // Skill ID 由目录名决定；frontmatter 的 name/description 负责展示和语义匹配。
        let metadata = Self.parseFrontmatter(content)

        let lines = metadata.body.components(separatedBy: .newlines)
        let titleLine = lines.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") })
        let title = titleLine?
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackSummary = lines.first {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }?.trimmingCharacters(in: .whitespacesAndNewlines)

        let directoryName = URL(fileURLWithPath: directoryPath).lastPathComponent
        let name = metadata.name?.isEmpty == false
            ? metadata.name!
            : (title?.isEmpty == false ? title! : directoryName)
        let summary = metadata.description?.isEmpty == false
            ? metadata.description!
            : (fallbackSummary ?? "暂无说明")

        return RegisteredSkill(
            id: directoryName,
            name: name,
            path: directoryPath,
            source: source,
            summary: summary,
            content: content,
            instructions: metadata.body,
            supportingFiles: supportingFiles(in: directoryPath)
        )
    }

    private func supportingFiles(in directoryPath: String) -> [String] {
        let base = URL(fileURLWithPath: directoryPath, isDirectory: true)
            .standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: base, isDirectory: true),
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var files: [String] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values?.isDirectory != true, url.lastPathComponent != "SKILL.md" else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            files.append(String(path.dropFirst(base.count + 1)))
        }

        return files.sorted().prefix(10).map { $0 }
    }

    /// 解析 SKILL.md 顶部的 YAML frontmatter：取出 name / description，并返回正文。
    ///
    /// frontmatter 约定为首尾各一行 `---`。这里做的是轻量解析，只认单行的 `key: value`，
    /// 足够覆盖 Skill 描述这类简单字段，不引入额外依赖。
    static func parseFrontmatter(
        _ content: String
    ) -> (name: String?, description: String?, body: String) {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        guard let first = lines.first,
              first.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, nil, content)
        }

        var closingIndex: Int?
        for index in 1..<lines.count where lines[index].trimmingCharacters(in: .whitespaces) == "---" {
            closingIndex = index
            break
        }
        guard let closing = closingIndex else { return (nil, nil, content) }

        var name: String?
        var description: String?
        for line in lines[1..<closing] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[trimmed.startIndex..<separator])
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = String(trimmed[trimmed.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch key {
            case "name": name = value
            case "description": description = value
            default: break
            }
        }

        let body = lines[(closing + 1)...].joined(separator: "\n")
        return (name, description, body)
    }

    func refreshModels() {
        guard !isRefreshingModels else { return }
        isRefreshingModels = true
        statusMessage = "正在连接 \(resolvedBaseURL) …"

        let client = LLMClient(
            baseURL: resolvedBaseURL,
            apiKey: resolvedAPIKey,
            model: model,
            timeout: 20,
            temperature: temperature
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await client.listModels()
                self.availableModels = models
                self.statusMessage = models.isEmpty
                    ? "服务已连通，但未返回模型列表"
                    : "已连接 · 发现 \(models.count) 个模型"
            } catch {
                self.availableModels = []
                self.statusMessage = error.localizedDescription
            }
            self.isRefreshingModels = false
        }
    }

    /// 在聊天窗口切换当前模型。改完即落盘（`settings` 派生自 `model`）。
    func selectModel(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recordRecentModel(trimmed)
        guard trimmed != model else { return }
        model = trimmed
        statusMessage = "已切换模型 · \(trimmed)"
    }

    /// 选择「最近使用」里的模型：跨服务时先切到对应服务，再选中模型。
    func selectRecentModel(_ recent: RecentModel) {
        if recent.providerID != providerID {
            applyProviderPreset(recent.providerID)
            // 目标服务未连接会弹连接窗；此时不应继续把模型切过去，等用户处理完连接。
            if pendingConnectProvider != nil { return }
        }
        selectModel(recent.model)
    }

    /// 选择「我的模型」里的收藏项：跨服务时先切到对应服务，再选中模型。
    func selectSavedModel(_ item: SavedModel) {
        if item.providerID != providerID {
            applyProviderPreset(item.providerID)
            // 目标服务未连接会弹连接窗；此时不应继续把模型切过去，等用户处理完连接。
            if pendingConnectProvider != nil { return }
        }
        selectModel(item.model)
    }

    /// 当前模型是否已在「我的模型」中。
    var isCurrentModelFavorite: Bool {
        favoriteModels.contains { $0.providerID == providerID && $0.model == resolvedModel }
    }

    /// 把当前模型加入「我的模型」；已存在则不重复添加。
    func addCurrentModelToFavorites() {
        guard !isCurrentModelFavorite else { return }
        let entry = makeSavedModel(providerID: providerID, model: resolvedModel)
        favoriteModels.append(entry)
        persistFavoriteModels()
        statusMessage = "已加入我的模型 · \(entry.title)"
    }

    /// 从「我的模型」移除一条收藏。
    func removeFavorite(_ item: SavedModel) {
        favoriteModels.removeAll { $0 == item }
        persistFavoriteModels()
        statusMessage = "已移除 · \(item.title)"
    }

    /// 组装收藏项：优先取在线列表里的展示名与版本号，取不到就用模型名兜底。
    private func makeSavedModel(providerID: String, model: String) -> SavedModel {
        let remote = providerID == self.providerID
            ? availableModels.first { $0.id == model }
            : nil
        return SavedModel(
            providerID: providerID,
            model: model,
            title: remote?.title ?? model,
            badge: remote?.badge
        )
    }

    /// 记录一次模型使用：置于最近列表顶部，最多保留 3 个。
    private func recordRecentModel(_ name: String) {
        let entry = RecentModel(providerID: providerID, model: name)
        recentModels.removeAll { $0 == entry }
        recentModels.insert(entry, at: 0)
        if recentModels.count > 3 {
            recentModels = Array(recentModels.prefix(3))
        }
        persistRecentModels()
    }

    /// 应用某个服务预设：联动重置地址与模型，并按需触发 Connect 弹窗（幂等）。
    func applyProviderPreset(_ id: String) {
        let preset = ProviderPreset.preset(for: id)
        let needsConnect = preset.apiKey.isEmpty && providerAPIKeys[id] == nil

        // 需要弹连接窗时，先记录切换前的状态，供取消时回滚。
        // 已在待连接状态则保留最早那份快照，避免连续切换把回滚点覆盖掉。
        if needsConnect, pendingConnectRollback == nil {
            pendingConnectRollback = ProviderSnapshot(
                providerID: providerID,
                baseURL: baseURL,
                model: model,
                apiKey: apiKey,
                availableModels: availableModels
            )
        }

        providerID = id
        baseURL = preset.baseURL
        model = preset.defaultModel
        availableModels = []

        if preset.apiKey.isEmpty {
            if needsConnect {
                apiKey = ""
                pendingConnectProvider = id
                statusMessage = "需要先连接 \(preset.name)"
            } else {
                apiKey = providerAPIKeys[id] ?? ""
                statusMessage = "已切换到 \(preset.name)"
                refreshModels()
            }
        } else {
            // 本地服务（如 Ollama）自带默认 Key：切过去立即拉取内置模型并展示。
            apiKey = preset.apiKey
            statusMessage = "已切换到 \(preset.name)"
            refreshModels()
        }
    }

    /// 在模型选择器里点选服务（与设置联动共用同一套逻辑）。
    func switchProvider(_ id: String) {
        guard id != providerID else { return }
        applyProviderPreset(id)
    }

    /// 连接云端服务：保存用户填的 API Key 并按需刷新模型列表。
    func connectCloudProvider(apiKey newKey: String) {
        guard let id = pendingConnectProvider else { return }
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            // 没有填入有效 Key 视为未连接成功，回滚到切换前的状态。
            cancelConnectProvider()
            return
        }
        pendingConnectRollback = nil
        pendingConnectProvider = nil
        providerAPIKeys[id] = key
        apiKey = key
        statusMessage = "已连接 \(ProviderPreset.preset(for: id).name)，正在获取模型…"
        refreshModels()
    }

    /// 取消连接弹窗：回滚到切换前的服务，避免 UI 已切换但无有效 Key 导致后续请求失败。
    func cancelConnectProvider() {
        if let snapshot = pendingConnectRollback {
            providerID = snapshot.providerID
            baseURL = snapshot.baseURL
            model = snapshot.model
            apiKey = snapshot.apiKey
            availableModels = snapshot.availableModels
            statusMessage = "已取消连接，保持 \(ProviderPreset.preset(for: snapshot.providerID).name)"
        }
        pendingConnectRollback = nil
        pendingConnectProvider = nil
    }

    // MARK: - 运行

    func start() async {
        guard !isRunning else { return }

        let task = taskInput.trimmingCharacters(in: .whitespacesAndNewlines)
        // 允许「只带附件」发送：只要有一条内联附件，空文本也可以作为一个任务。
        guard !task.isEmpty || !pendingAttachments.isEmpty else { return }

        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else {
            transcript.append(.error(AgentError.missingWorkspace.localizedDescription))
            touch()
            return
        }

        // 每次任务开始都重新扫描，保证新加/更新的 Skill 能立即进入本轮索引。
        refreshSkills()
        currentTurnSkills = injectedSkills
        currentTurnTriggeredSkillIDs.removeAll()
        didLogCurrentTurnSkillRate = false
        currentTurnHistoryRoundCount = nil

        // 用户附件是「任务目标路径」，与运行时权限快照分开记录，避免把技能目录误当成用户指定路径。
        userTaskAuthorizedItems = authorizedItems
        // 运行时授权 = 会话级持久授权 + 本轮新上传 + 技能目录。
        // 会话级授权落盘保存，保证上传过的目录在后续轮次与子 Agent 中依然有效。
        var runtimeItems = session.authorizedPaths + authorizedItems
        for root in skillReadableRoots {
            for item in expandForAuthorization(root) {
                runtimeItems.append(item)
            }
        }
        activeAuthorizedItems = AppViewModel.dedupeAuthorized(runtimeItems)

        // 保留会话历史以支持连续对话；Skill 目录每轮通过动态工具 schema 单独提供。
        // 用户明确引用上文时，在运行日志中标记为显式历史引用。
        let referencesPriorAnswer = Self.referencesPriorAnswer(task)
        currentTurnHistoryPolicy = referencesPriorAnswer
            ? "保留完整历史（用户请求明确引用上文）"
            : "保留会话历史（模型根据最新请求和 Skill 指令作答）"

        let safety = SafetyGuard(
            rootPath: workspace,
            allowWrite: allowWrite,
            autoRunEnabled: autoRunEnabled,
            autoRunCommands: autoRunCommands,
            extraDangerous: extraDangerousPatterns,
            authorizedPaths: activeAuthorizedItems.map(\.path)
        )
        let tools = AgentTools(
            safety: safety,
            workspace: safety.root,
            skills: currentTurnSkills,
            mcpTools: mcpManager.agentTools(),
            allowOrchestration: true
        )
        let client = LLMClient(
            baseURL: resolvedBaseURL,
            apiKey: resolvedAPIKey,
            model: resolvedModel,
            timeout: timeout,
            temperature: temperature
        )
        let config = AgentRunConfig(
            workspacePath: safety.root,
            dialect: dialect,
            maxSteps: maxSteps,
            temperature: temperature,
            timeout: timeout,
            allowWrite: allowWrite,
            requireApproval: false,
            extraAllowedCommands: autoRunCommands,
            extraDangerousPatterns: extraDangerousPatterns
        )
        let engine = AgentEngine(
            client: client,
            tools: tools,
            config: config
        )

        // 只带附件、没有文字时，补一句默认指令，给模型一个明确任务上下文。
        let taskForModel = task.isEmpty ? "请查看我上传的附件，并说明你对它的理解。" : task
        let effectiveTask = buildTaskForModel(taskForModel)

        // 内联附件随本轮请求发出；转录里只保留展示信息（缩略图），避免会话文件被原图撑大。
        let turnAttachments = pendingAttachments
        // 气泡回显：内联附件 + 本轮上传的路径（文件/目录），让用户确认「我确实传了」。
        let turnAttachmentsForDisplay = turnAttachments.map(\.displayOnly)
            + pendingUploadedPaths.map(Self.pathChip)

        // 像聊天一样累积：不重置转录，只在末尾追加本轮提问。
        currentTurnStart = transcript.count
        transcript.append(.notice(bootstrapLogNotice()))
        transcript.append(.user(task, attachments: turnAttachmentsForDisplay))
        persistSession()

        taskInput = ""
        authorizedItems = []
        pendingAttachments = []
        pendingUploadedPaths = []
        streamingItemID = nil
        stepIndex = 0
        stepTotal = maxSteps
        isRunning = true
        statusMessage = "运行中 · \(resolvedModel)"
        runPhaseTitle = "正在理解你的需求"
        runPhaseDetail = "正在装配上下文"
        touch()

        // 上下文装配：必要时先把较早的历史压成滚动摘要，再计算本轮真正带入的历史与启动装载块。
        // 放在这里（isRunning 已置位）是为了压缩期间用户重复发送会被上面的 guard 挡住。
        let assembled = await prepareContextForTurn(client: client)
        let history = assembled.history
        let bootstrap = assembled.bootstrap
        runPhaseDetail = "已装载 \(bootstrapSummary)，正在规划执行步骤"

        let executor: AgentEngine.Executor = { [weak self] invocation, runID in
            guard let self else {
                return .failure("会话已结束")
            }
            return await self.perform(invocation, runID: runID, tools: tools)
        }
        // 放到 detached 上跑：SSE 解析与工具调度都不占主线程，界面在流式输出时依然顺滑。
        runTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                for try await event in engine.run(
                    task: effectiveTask,
                    history: history,
                    bootstrap: bootstrap,
                    attachments: turnAttachments,
                    executor: executor
                ) {
                    await self.apply(event)
                }
            } catch is CancellationError {
                await self.apply(.notice("已停止"))
            } catch {
                await self.apply(.failed(error.localizedDescription))
            }
            await self.finishRun()
        }
    }

    func stop() {
        runTask?.cancel()
        runTask = nil
        denyAllPending()
        appendCurrentTurnSkillRate()
        isRunning = false
        statusMessage = "已停止"
        runPhaseTitle = "任务已停止"
        runPhaseDetail = "你可以修改需求后重新发送。"
        persistSession()
        touch()
    }

    func newSession() {
        startNewSession()
    }

    private func finishRun() {
        isRunning = false
        runTask = nil
        streamingItemID = nil
        activeAuthorizedItems = []
        if case .some = pendingApproval { pendingApproval = nil }
        denyAllPending()
        statusMessage = "就绪"
        runPhaseTitle = "等待开始"
        runPhaseDetail = workspacePath.isEmpty ? "选择工作区后，输入你的任务并发送。" : "准备就绪，随时可以发送新任务。"
        persistSession()
        touch()
    }

    // MARK: - 工具执行（含人工审批）

    private func perform(
        _ invocation: ToolInvocation,
        runID: UUID,
        tools: AgentTools
    ) async -> ToolExecutionResult {
        var promptedPaths = Set<String>()

        // MCP 工具完全在 workspace 沙箱之外运行，不经过同步的 plan/commit；
        // 在这一层拦截，转交给 MCPManager 并走独立的审批闸门。
        if invocation.tool == .mcp {
            return await performMCPTool(invocation)
        }

        // 编排工具需要访问会话与子 Agent 运行时，同样在 plan 之前异步拦截。
        // 仅当本轮工具集开启了编排（即 Manager）才受理，子 Agent 不会走到这里。
        if tools.allowOrchestration {
            switch invocation.tool {
            case .spawnAgent:
                return performSpawnAgent(invocation)
            case .assignTask:
                return await performAssignTask(invocation)
            default:
                break
            }
        }

        while true {
            let currentTools = makeRuntimeTools(fallback: tools)
            let plan = await Task.detached(priority: .userInitiated) {
                currentTools.plan(invocation)
            }.value

            switch plan {
            case .ready(let result):
                if let path = authorizationPathIfNeeded(
                    result: result,
                    invocation: invocation,
                    promptedPaths: promptedPaths
                ) {
                    promptedPaths.insert(path)
                    beginWaitingApproval(runID: runID)
                    let granted = await requestAuthorizationIfNeeded(for: path, tool: invocation.tool)
                    endWaitingApproval(runID: runID)
                    if granted {
                        continue
                    }
                    return ToolExecutionResult(output: result.output, status: .denied, change: nil)
                }

                if let request = commandApprovalIfNeeded(
                    result: result,
                    invocation: invocation,
                    tools: currentTools
                ) {
                    // 等待用户确认期间，工具行与阶段卡片都切到「等待确认」，避免看起来像还在执行。
                    beginWaitingApproval(runID: runID)
                    let approved = await requestApproval(request)
                    endWaitingApproval(runID: runID)
                    guard approved else {
                        return ToolExecutionResult(output: result.output, status: .denied, change: nil)
                    }

                    if case .execute(let action) = request.intent {
                        runPhaseTitle = actionTitle(for: invocation.tool)
                        runPhaseDetail = "已按你的选择继续执行当前命令"
                        let committed = await Task.detached(priority: .userInitiated) {
                            currentTools.commit(action)
                        }.value
                        return committed
                    }
                    return result
                }

                return result

            case .pending(let action, let change):
                runPhaseTitle = actionTitle(for: invocation.tool)
                if let change {
                    runPhaseDetail = "直接执行改动：\(change.path)"
                } else {
                    runPhaseDetail = actionDetail(for: invocation.tool, summary: invocation.summary)
                }
                let committed = await Task.detached(priority: .userInitiated) {
                    currentTools.commit(action)
                }.value
                return committed
            }
        }
    }

    /// MCP 工具的执行：反查 server 与工具后调用外部进程。
    private func performMCPTool(_ invocation: ToolInvocation) async -> ToolExecutionResult {
        guard let namespaced = invocation.rawToolName,
              let resolved = mcpManager.resolve(namespaced: namespaced) else {
            return .failure("ERROR: MCP 工具不可用（\(invocation.summary)）。请确认对应 server 处于 Ready。")
        }

        runPhaseTitle = "正在调用 MCP 工具"
        runPhaseDetail = "\(resolved.serverID) · \(resolved.tool)"
        touch()

        let arguments = (invocation.arguments.objectValue ?? [:]).mapValues(\.anyValue)
        do {
            let text = try await mcpManager.callTool(
                serverID: resolved.serverID,
                tool: resolved.tool,
                arguments: arguments
            )
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return .ok(
                "MCP 工具 \(resolved.serverID) · \(resolved.tool) 返回：\n\(trimmed.isEmpty ? "(无输出)" : trimmed)"
            )
        } catch {
            return .failure("ERROR: MCP 调用失败（\(resolved.serverID) · \(resolved.tool)）：\(error.localizedDescription)")
        }
    }

    // MARK: - 子 Agent 编排

    /// 创建子 Agent：写入当前会话的 agents 列表。scope 仅限当前会话。
    private func performSpawnAgent(_ invocation: ToolInvocation) -> ToolExecutionResult {
        let name = (invocation.arguments["name"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .failure("ERROR: spawn_agent 缺少 name 参数。")
        }
        if session.agents.contains(where: { $0.name == name }) {
            return .ok("已存在名为「\(name)」的子 Agent，可直接用 assign_task 派发任务，无需重复创建。")
        }

        let role = (invocation.arguments["role"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = (invocation.arguments["model"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let agent = SessionAgent(name: name, role: role, model: modelName)
        session.agents.append(agent)
        selectedAgentID = agent.id
        persistSession()
        touch()

        let modelNote = modelName.isEmpty ? resolvedModel : modelName
        return .ok("""
        OK: 已创建子 Agent「\(name)」。
        - 职责：\(role.isEmpty ? "未指定" : role)
        - 模型：\(modelNote)
        现在可以用 assign_task(agent: "\(name)", task: "…") 把具体任务派发给它。
        """)
    }

    /// 派发任务：同步运行子 Agent 到完成，把结果摘要回灌给 Manager（作为工具结果）。
    private func performAssignTask(_ invocation: ToolInvocation) async -> ToolExecutionResult {
        let key = (invocation.arguments["agent"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let brief = (invocation.arguments["task"]?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !brief.isEmpty else {
            return .failure("ERROR: assign_task 缺少 task 参数。")
        }
        guard let index = session.agents.firstIndex(where: { $0.name == key || $0.id.uuidString == key }) else {
            let names = session.agents.map(\.name).joined(separator: "、")
            return .failure("ERROR: 未找到子 Agent「\(key)」。当前可用：\(names.isEmpty ? "（无，请先 spawn_agent）" : names)")
        }
        return await runSubAgent(at: index, brief: brief)
    }

    /// 用独立的 `AgentEngine` 循环把简报跑到底，返回其最终摘要。
    /// 子 Agent 使用全新上下文，只收到任务简报；不持有编排工具，保证深度为 1。
    private func runSubAgent(at index: Int, brief: String) async -> ToolExecutionResult {
        guard session.agents.indices.contains(index) else {
            return .failure("ERROR: 子 Agent 不存在。")
        }
        let agent = session.agents[index]

        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else {
            return .failure("ERROR: 未选择工作区，无法运行子 Agent。")
        }

        session.agents[index].status = .busy
        session.agents[index].items.append(.user(brief))
        session.agents[index].items.append(.notice("已接收派发任务，开始执行"))
        runPhaseTitle = "正在派发任务"
        runPhaseDetail = "子 Agent「\(agent.name)」执行中"
        persistSession()
        touch()

        let safety = SafetyGuard(
            rootPath: workspace,
            allowWrite: allowWrite,
            autoRunEnabled: autoRunEnabled,
            autoRunCommands: autoRunCommands,
            extraDangerous: extraDangerousPatterns,
            authorizedPaths: activeAuthorizedItems.map(\.path)
        )
        let tools = AgentTools(
            safety: safety,
            workspace: safety.root,
            skills: currentTurnSkills,
            mcpTools: mcpManager.agentTools(),
            allowOrchestration: false
        )
        let modelName = agent.model.isEmpty ? resolvedModel : agent.model
        let client = LLMClient(
            baseURL: resolvedBaseURL,
            apiKey: resolvedAPIKey,
            model: modelName,
            timeout: timeout,
            temperature: temperature
        )
        let config = AgentRunConfig(
            workspacePath: safety.root,
            dialect: dialect,
            maxSteps: maxSteps,
            temperature: temperature,
            timeout: timeout,
            allowWrite: allowWrite,
            requireApproval: false,
            extraAllowedCommands: autoRunCommands,
            extraDangerousPatterns: extraDangerousPatterns
        )
        let engine = AgentEngine(client: client, tools: tools, config: config)

        let executor: AgentEngine.Executor = { [weak self] invocation, runID in
            guard let self else { return .failure("会话已结束") }
            return await self.perform(invocation, runID: runID, tools: tools)
        }

        var finalText = ""
        var failed = false
        do {
            for try await event in engine.run(
                task: brief,
                history: [],
                bootstrap: subAgentBootstrap(for: agent),
                attachments: [],
                executor: executor
            ) {
                applyAgentEvent(event, at: index)
                switch event {
                case .finished(let text): finalText = text
                case .failed(let text): finalText = text; failed = true
                default: break
                }
            }
        } catch is CancellationError {
            if session.agents.indices.contains(index) { session.agents[index].status = .idle }
            return .failure(Self.agentReport(name: agent.name, token: "idle", label: "已取消", summary: "执行被取消，未产出结果。"))
        } catch {
            if session.agents.indices.contains(index) {
                session.agents[index].status = .idle
                session.agents[index].items.append(.error(error.localizedDescription))
            }
            persistSession()
            return .failure(Self.agentReport(name: agent.name, token: "error", label: "出错", summary: error.localizedDescription))
        }

        // UI 只区分空闲/忙碌，跑完即回到空闲；成败通过回灌给 Manager 的结果 token 表达。
        if session.agents.indices.contains(index) {
            session.agents[index].status = .idle
        }
        let summary = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        persistSession()
        touch()

        // 把子 Agent 的终态与结果一起结构化回灌给 Manager（作为 assign_task 的工具结果）。
        let report = failed
            ? Self.agentReport(name: agent.name, token: "error", label: "出错", summary: summary)
            : Self.agentReport(name: agent.name, token: "done", label: "已完成", summary: summary)
        return failed ? .failure(report) : .ok(report)
    }

    /// assign_task 回灌给 Manager 的结构化报告：终态 token + 结果摘要，便于 Manager 判断下一步。
    private static func agentReport(name: String, token: String, label: String, summary: String) -> String {
        let body = summary.isEmpty ? "（无输出）" : summary
        return """
        子 Agent「\(name)」执行结束。
        - 状态：\(token)（\(label)）
        - 结果：\(body)
        """
    }

    /// 子 Agent 的系统背景：角色 + 上下文隔离说明 + 会话级已授权路径。
    private func subAgentBootstrap(for agent: SessionAgent) -> String {
        let role = agent.role.isEmpty ? "完成分配给你的具体任务" : agent.role
        var text = """
        你是本会话的子 Agent「\(agent.name)」，拥有独立的上下文。
        你的职责：\(role)
        你只负责被派发的这一件事；完成后给出简短、可核对的结果摘要，包含：实际创建/修改的文件绝对路径、验证结论、遗留问题。
        不要尝试创建或调度其他 Agent。
        """
        // 会话级已授权路径：让子 Agent 与 Manager 共享同一份权限认知，直接使用绝对路径。
        let grants = authorizedPathsPromptBlock(session.authorizedPaths)
        if !grants.isEmpty { text += "\n\n" + grants }
        return text
    }

    /// 把子 Agent 的事件写进它自己的转录（不回灌 Manager 的 transcript）。
    private func applyAgentEvent(_ event: AgentEvent, at index: Int) {
        guard session.agents.indices.contains(index) else { return }
        switch event {
        case .stepStarted, .assistantDelta:
            break
        case .assistantMessage(let text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                session.agents[index].items.append(.assistant(text))
            }
        case .notice(let text):
            session.agents[index].items.append(.notice(text))
        case .toolStarted(let run):
            session.agents[index].items.append(.tool(run))
        case .toolFinished(let runID, let output, let status, let change):
            finishAgentTool(at: index, runID: runID, output: output, status: status, change: change)
        case .finished(let text):
            session.agents[index].items.append(.summary(text))
        case .failed(let text):
            session.agents[index].items.append(.error(text))
        }
        touch()
    }

    private func finishAgentTool(
        at index: Int,
        runID: UUID,
        output: String,
        status: ToolRun.Status,
        change: FileChange?
    ) {
        guard session.agents.indices.contains(index) else { return }
        for itemIndex in session.agents[index].items.indices {
            if case .tool(var run) = session.agents[index].items[itemIndex].kind, run.id == runID {
                run.status = status
                run.output = output
                if let change { run.change = change }
                session.agents[index].items[itemIndex].kind = .tool(run)
                return
            }
        }
    }

    private func requestApproval(_ request: ApprovalRequest) async -> Bool {
        return await withCheckedContinuation { continuation in
            approvalContinuations[request.id] = continuation
            pendingApproval = request
        }
    }

    /// 进入「等待用户确认」：阶段卡片改文案，并把对应的工具行标成「等待确认」。
    private func beginWaitingApproval(runID: UUID) {
        waitingApprovalRunID = runID
        updateToolStatus(runID: runID, to: .waitingApproval)
        runPhaseTitle = "等待你的确认"
        runPhaseDetail = "当前步骤已暂停，处理完确认后会自动继续。"
        touch()
    }

    /// 退出「等待用户确认」：恢复工具行的进行中状态，后续由引擎的正常事件收尾。
    private func endWaitingApproval(runID: UUID) {
        if waitingApprovalRunID == runID { waitingApprovalRunID = nil }
        updateToolStatus(runID: runID, to: .running)
        touch()
    }

    private func updateToolStatus(runID: UUID, to status: ToolRun.Status) {
        for index in transcript.indices {
            if case .tool(var run) = transcript[index].kind, run.id == runID {
                run.status = status
                transcript[index].kind = .tool(run)
                return
            }
        }
    }

    func approvePending() {
        resolvePending(approved: true)
    }

    func denyPending() {
        resolvePending(approved: false)
    }

    /// 审批弹窗里的「总是允许」：放行当前命令，并把这个可执行文件加入「自动放行清单」，
    /// 之后同类命令直接通过。偏好会在设置面板里同步显示，也能随时改。
    func approvePendingAlways() {
        if let request = pendingApproval,
           case .execute(.command(let command, _, _)) = request.intent,
           let argv = SafetyGuard.shellSplit(command) {
            let effective = SafetyGuard.stripEnvAssignments(argv)
            if var program = effective.first {
                if program.hasPrefix("./") { program = String(program.dropFirst(2)) }
                if !program.isEmpty { rememberAutoRunCommand(program) }
            }
        }
        resolvePending(approved: true)
    }

    /// 把命令加入自动放行清单，并立即落盘。清单为空时先铺上内置默认，
    /// 避免「只加一条就丢掉全部默认规则」。
    private func rememberAutoRunCommand(_ command: String) {
        var lines = splitLines(autoRunRulesText)
        if lines.isEmpty { lines = SafetyGuard.defaultAutoRunCommands }
        guard !lines.contains(command) else { return }
        lines.append(command)
        autoRunRulesText = lines.joined(separator: "\n")
        saveSettings()
    }

    /// 恢复内置默认的自动放行清单（写入内置默认，覆盖用户自定义）。
    func resetAutoRunRules() {
        autoRunRulesText = SafetyGuard.defaultAutoRunCommands.joined(separator: "\n")
        saveSettings()
    }

    /// 进入编辑模式前调用：若尚未写入自定义清单（空），先把内置默认写入，方便直接增删改。
    func seedAutoRunRulesIfEmpty() {
        guard splitLines(autoRunRulesText).isEmpty else { return }
        autoRunRulesText = SafetyGuard.defaultAutoRunCommands.joined(separator: "\n")
        saveSettings()
    }

    private func resolvePending(approved: Bool) {
        guard let request = pendingApproval else {
            return
        }
        pendingApproval = nil
        approvalContinuations.removeValue(forKey: request.id)?.resume(returning: approved)
    }

    private func denyAllPending() {
        let waiting = approvalContinuations
        approvalContinuations.removeAll()
        pendingApproval = nil
        waitingApprovalRunID = nil
        for (_, continuation) in waiting {
            continuation.resume(returning: false)
        }
    }

    // MARK: - 事件 → 界面状态

    private func apply(_ event: AgentEvent) {
        switch event {
        case .stepStarted(let index, let total):
            stepIndex = index
            stepTotal = total
            statusMessage = "处理中 · 第 \(index)/\(total) 步"
            if runPhaseTitle == "等待开始" || runPhaseTitle == "正在理解你的需求" {
                runPhaseTitle = "正在处理任务"
            }
            runPhaseDetail = "第 \(index) / \(total) 步"

        case .assistantDelta(let chunk):
            let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                runPhaseTitle = "正在整理结果"
                runPhaseDetail = "把执行结果整理成更易读的回复"
            }

        case .assistantMessage(let text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                transcript.append(.assistant(text))
                runPhaseTitle = "正在整理结果"
                runPhaseDetail = "正在生成最终回复"
            }

        case .notice(let text):
            transcript.append(.notice(text))
            applyNotice(text)

        case .toolStarted(let run):
            // 若这行工具已经在等确认（toolStarted 与审批请求存在竞态），直接以「等待确认」落地。
            if waitingApprovalRunID == run.id {
                var waiting = run
                waiting.status = .waitingApproval
                transcript.append(.tool(waiting))
            } else {
                transcript.append(.tool(run))
                runPhaseTitle = actionTitle(for: run.tool)
                runPhaseDetail = actionDetail(for: run.tool, summary: run.summary)
            }

        case .toolFinished(let runID, let output, let status, let change):
            finishTool(runID: runID, output: output, status: status, change: change)
            if status == .succeeded,
               let run = transcript.compactMap({ item -> ToolRun? in
                   guard case .tool(let value) = item.kind, value.id == runID else { return nil }
                   return value
               }).first,
               run.tool == .skill {
                currentTurnTriggeredSkillIDs.insert(run.summary)
            }
            switch status {
            case .succeeded:
                if let change {
                    runPhaseTitle = "代码已更新"
                    runPhaseDetail = "\(change.path) 变更 +\(change.addedLines) / -\(change.removedLines)"
                } else {
                    runPhaseTitle = "当前步骤已完成"
                    runPhaseDetail = brief(output)
                }
            case .failed:
                runPhaseTitle = "遇到一点问题，正在调整"
                runPhaseDetail = brief(output)
            case .denied:
                runPhaseTitle = "操作已取消"
                runPhaseDetail = "我会基于你的选择继续调整方案"
            case .waitingApproval:
                runPhaseTitle = "等待你的确认"
            case .running:
                break
            }

        case .finished(let text):
            let result = buildGroundedSummary(modelText: text)
            transcript.append(.summary(result))
            appendCurrentTurnSkillRate()
            streamingItemID = nil
            statusMessage = "执行完成"
            runPhaseTitle = "任务已完成"
            runPhaseDetail = "最终结果已经整理好了。"
            fireHooks(event: .taskCompleted, summary: result, error: nil)

        case .failed(let text):
            transcript.append(.error(text))
            appendCurrentTurnSkillRate()
            streamingItemID = nil
            statusMessage = "执行失败"
            runPhaseTitle = "执行失败"
            runPhaseDetail = brief(text)
            fireHooks(event: .taskFailed, summary: text, error: text)
        }
        touch()
    }

    /// 记录本轮被模型路由选择且成功加载的 Skill 数 / 本轮可用 Skill 总数。
    /// 这是「加载命中率」，不是模型遵循 Skill 风格的质量评分。
    private func appendCurrentTurnSkillRate() {
        guard !didLogCurrentTurnSkillRate else { return }
        didLogCurrentTurnSkillRate = true

        let hits = currentTurnSkills.filter { currentTurnTriggeredSkillIDs.contains($0.id) }
        let misses = currentTurnSkills.filter { !currentTurnTriggeredSkillIDs.contains($0.id) }
        let denominator = currentTurnSkills.count
        let percent = denominator == 0 ? nil : Int((Double(hits.count) / Double(denominator) * 100).rounded())
        let hitNames = hits.isEmpty ? "无" : hits.map { skill in
            "\(skill.name)（skill 工具）"
        }.joined(separator: "、")
        let missNames = misses.isEmpty ? "无" : misses.map(\.name).joined(separator: "、")
        let loadedNames = denominator == 0 ? "无" : currentTurnSkills.map(\.name).joined(separator: "、")
        let ratio = percent.map { "\(hits.count)/\(denominator)（\($0)%）" } ?? "0/0（无 Skill 注入）"

        transcript.append(.notice(
            "本轮 Skill 命中率：\(ratio)；触发：\(hitNames)；未触发：\(missNames)；本轮可用：\(loadedNames)。命中表示模型路由选择了 Skill 且客户端成功加载正文，不代表模型完全遵循了 Skill 内容。"
        ))
    }

    private func approvalDetail(for invocation: ToolInvocation, change: FileChange?) -> String {
        switch invocation.tool {
        case .runCommand:
            return invocation.summary.isEmpty ? "准备执行命令，等待你确认。" : "准备执行命令：\(invocation.summary)"
        case .editFile, .writeFile:
            if let change {
                return "准备修改 \(change.path)，请确认这次改动。"
            }
            return invocation.summary.isEmpty ? "准备写入文件，请确认这次改动。" : "准备修改 \(invocation.summary)，请确认这次改动。"
        case .skill, .listDir, .readFile, .search:
            return actionDetail(for: invocation.tool, summary: invocation.summary)
        case .mcp:
            return invocation.summary.isEmpty ? "准备调用外部 MCP 工具，请确认。" : "准备调用 MCP 工具：\(invocation.summary)"
        case .spawnAgent, .assignTask:
            return actionDetail(for: invocation.tool, summary: invocation.summary)
        }
    }

    private func actionTitle(for tool: AgentTool) -> String {
        switch tool {
        case .skill:
            return "正在加载 Skill 指令"
        case .listDir:
            return "正在查看项目结构"
        case .readFile:
            return "正在阅读相关文件"
        case .editFile, .writeFile:
            return "正在处理代码改动"
        case .search:
            return "正在搜索相关内容"
        case .runCommand:
            return "正在执行验证命令"
        case .mcp:
            return "正在调用 MCP 工具"
        case .spawnAgent:
            return "正在创建子 Agent"
        case .assignTask:
            return "正在派发任务给子 Agent"
        }
    }

    private func actionDetail(for tool: AgentTool, summary: String) -> String {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tool {
        case .skill:
            return "按 Skill ID 加载：\(text)"
        case .listDir:
            return text.isEmpty ? "先了解项目目录和文件结构" : "查看目录：\(text)"
        case .readFile:
            return text.isEmpty ? "读取代码上下文，确认真实内容" : "读取文件：\(text)"
        case .editFile, .writeFile:
            return text.isEmpty ? "准备落地这次代码调整" : "处理文件：\(text)"
        case .search:
            return text.isEmpty ? "检索相关代码与关键字" : "搜索：\(text)"
        case .runCommand:
            return text.isEmpty ? "运行命令验证结果" : "执行：\(text)"
        case .mcp:
            return text.isEmpty ? "调用外部 MCP 工具" : "调用 MCP 工具：\(text)"
        case .spawnAgent:
            return text.isEmpty ? "创建一个专职子 Agent" : "创建子 Agent：\(text)"
        case .assignTask:
            return text.isEmpty ? "把任务派发给子 Agent" : "派发任务给：\(text)"
        }
    }

    private func applyNotice(_ text: String) {
        if text.contains("空响应") {
            runPhaseTitle = "模型暂无有效输出"
            runPhaseDetail = "正在自动重试，继续推进任务"
            return
        }
        if text.contains("解析出调用") {
            runPhaseTitle = "已识别执行动作"
            runPhaseDetail = "模型用了文本描述调用，我已经自动接上继续执行"
            return
        }
        if text.contains("重复调用") {
            runPhaseTitle = "正在收束结果"
            runPhaseDetail = "检测到重复动作，已切换到总结模式"
            return
        }
        runPhaseDetail = brief(text)
    }

    private func brief(_ text: String, limit: Int = 72) -> String {
        let oneLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(limit)) + "..."
    }

    private func touch() { scrollTick &+= 1 }

    private func appendAssistantDelta(_ chunk: String) {
        if let id = streamingItemID, let index = transcript.firstIndex(where: { $0.id == id }) {
            if case .assistant(let text) = transcript[index].kind {
                transcript[index].kind = .assistant(text + chunk)
            }
        } else {
            let item = TranscriptItem.assistant(chunk)
            streamingItemID = item.id
            transcript.append(item)
        }
        touch()
    }

    private func setRunStatus(_ runID: UUID, _ status: ToolRun.Status) {
        for index in transcript.indices {
            if case .tool(var run) = transcript[index].kind, run.id == runID {
                run.status = status
                transcript[index].kind = .tool(run)
                touch()
                return
            }
        }
    }

    /// 只输出用户关心的事实：真正落盘的路径、关键验证结论、以及需要注意的问题。
    /// 内部校验命令与模型过程放到日志中心，不挤到主结果卡片。
    private func buildGroundedSummary(modelText: String) -> String {
        var results: [String] = []
        var extraNotes: [String] = []
        var warnings: [String] = []
        var seenPaths = Set<String>()
        var seenWarningKeys = Set<String>()

        // 只统计本轮任务产生的工具结果；历史轮次的结论已经各自成为独立卡片。
        let start = min(currentTurnStart, transcript.count)
        for item in transcript[start...] {
            guard case .tool(let run) = item.kind else { continue }

            switch run.status {
            case .succeeded:
                if let change = run.change {
                    let absolutePath = extractValue(for: "absolute_path:", in: run.output) ?? resolvedAbsolutePath(for: change.path)
                    guard seenPaths.insert(absolutePath).inserted else { continue }
                    let verb = change.isNewFile ? "已创建" : "已修改"
                    results.append("- \(verb)：\(absolutePath)")
                } else if run.tool == .runCommand, shouldIncludeCommandInSummary(run) {
                    let command = brief(run.summary.isEmpty ? run.argumentsText : run.summary, limit: 80)
                    let output = brief(run.output, limit: 80)
                    extraNotes.append(output.isEmpty ? "- 已执行：\(command)" : "- 已执行：\(command) → \(output)")
                }
            case .failed:
                let name = brief(run.summary.isEmpty ? run.tool.displayName : run.summary, limit: 80)
                let reason = brief(run.output, limit: 90)
                let warningKey = "\(run.tool.rawValue)|\(name)|\(reason)"
                guard seenWarningKeys.insert(warningKey).inserted else { continue }
                warnings.append("- 未完成：\(name)（\(reason)）")
            case .running, .waitingApproval, .denied:
                continue
            }
        }

        var sections: [String] = []

        // 模型本轮的自然语言答复：这是用户最想看到的内容，必须在结果卡片里保留。
        // 之前只要本轮有工具结果就把它整段丢掉，导致「问了问题却只看到文件列表」。
        let answer = modelText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !answer.isEmpty, !Self.looksLikeToolCallJSON(answer) {
            sections.append(formattedFallbackSummary(answer))
        }

        if !results.isEmpty {
            sections.append("执行结果：\n" + results.joined(separator: "\n"))
        }
        if !extraNotes.isEmpty {
            sections.append("额外补充：\n" + extraNotes.joined(separator: "\n"))
        }
        if !warnings.isEmpty {
            sections.append("需要注意：\n" + warnings.joined(separator: "\n"))
        }

        guard !sections.isEmpty else { return "本次没有采集到可确认的执行结果。" }
        return sections.joined(separator: "\n\n")
    }

    /// 判断一段文本是否只是「工具调用 JSON」——这类内容不该作为最终答复展示，
    /// 也不该作为 assistant 历史回灌（否则模型会反复模仿，出现「上一条答案串味」）。
    static func looksLikeToolCallJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return false }
        guard let value = JSONValue.parse(trimmed) else { return false }

        let items: [JSONValue]
        if case .array(let array) = value { items = array } else { items = [value] }

        let nameKeys = ["name", "tool", "tool_name", "function"]
        let argumentKeys = ["arguments", "parameters", "args", "input", "params"]

        for item in items {
            guard case .object(let dict) = item else { continue }
            let hasName = nameKeys.contains { dict[$0]?.stringValue?.isEmpty == false }
            let hasArguments = argumentKeys.contains { dict[$0] != nil }
            if hasName && hasArguments { return true }
        }
        return false
    }

    private func extractValue(for prefix: String, in text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(prefix) {
                return trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private func resolvedAbsolutePath(for relativePath: String) -> String {
        let base = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || relativePath == "." { return relativePath }
        if relativePath.hasPrefix("/") { return relativePath }
        return (base as NSString).appendingPathComponent(relativePath)
    }

    private func shouldIncludeCommandInSummary(_ run: ToolRun) -> Bool {
        let command = (run.summary.isEmpty ? run.argumentsText : run.summary)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !command.isEmpty else { return false }

        let internalPrefixes = [
            "cat ", "ls ", "pwd", "sed ", "head ", "tail ", "rg ", "grep ",
            "find ", "wc ", "stat ", "file ", "which ", "echo "
        ]
        if internalPrefixes.contains(where: { command.hasPrefix($0) }) {
            return false
        }
        return true
    }

    private func formattedFallbackSummary(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        if text.contains("```") { return text }
        guard let language = likelyCodeLanguage(in: text) else { return text }
        return "```\(language)\n\(text)\n```"
    }

    private func likelyCodeLanguage(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<") {
            return "xml"
        }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return "json"
        }
        if trimmed.contains("import SwiftUI") || trimmed.contains("struct ") || trimmed.contains("func ") {
            return "swift"
        }
        if trimmed.contains("fun ") || trimmed.contains("val ") || trimmed.contains("android:") {
            return "kotlin"
        }
        if trimmed.contains("def ") || trimmed.contains("import ") {
            return "python"
        }
        return nil
    }

    private func makeRuntimeTools(fallback: AgentTools) -> AgentTools {
        let workspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workspace.isEmpty else { return fallback }

        let safety = SafetyGuard(
            rootPath: workspace,
            allowWrite: allowWrite,
            autoRunEnabled: autoRunEnabled,
            autoRunCommands: autoRunCommands,
            extraDangerous: extraDangerousPatterns,
            authorizedPaths: activeAuthorizedItems.map(\.path)
        )
        return AgentTools(
            safety: safety,
            workspace: safety.root,
            skills: fallback.skills,
            allowOrchestration: fallback.allowOrchestration
        )
    }

    private func authorizationPathIfNeeded(
        result: ToolExecutionResult,
        invocation: ToolInvocation,
        promptedPaths: Set<String>
    ) -> String? {
        guard result.status == .failed else { return nil }

        let output = result.output.lowercased()
        let isPermissionIssue =
            output.contains("denied:") ||
            output.contains("路径越界") ||
            output.contains("拒绝访问") ||
            output.contains("operation not permitted") ||
            output.contains("permission denied")
        guard isPermissionIssue else { return nil }
        guard let rawPath = requestedPath(from: invocation) else { return nil }

        let normalized = SafetyGuard.normalize(rawPath)
        guard normalized.hasPrefix("/") else { return nil }
        guard !promptedPaths.contains(normalized) else { return nil }
        return normalized
    }

    private func commandApprovalIfNeeded(
        result: ToolExecutionResult,
        invocation: ToolInvocation,
        tools: AgentTools
    ) -> ApprovalRequest? {
        guard invocation.tool == .runCommand else { return nil }
        guard result.status == .failed else { return nil }
        guard result.output.hasPrefix("DENIED:") else { return nil }
        guard let rawCommand = invocation.arguments["command"]?.stringValue else { return nil }

        let override = tools.overrideCommandAction(from: rawCommand)
        guard case .success(let action) = override else {
            return nil
        }

        return ApprovalRequest(
            id: UUID(),
            tool: invocation.tool,
            title: "命令需你确认",
            summary: rawCommand,
            detail: """
当前命令没有自动执行，原因：
\(result.output)

「继续执行这一次」只放行本次；「总是允许」会把它加入「自动放行清单」，之后同类命令直接通过（可在设置的「自动放行模式」里修改或恢复默认）。
""",
            confirmTitle: "继续执行这一次",
            intent: .execute(action),
            change: nil
        )
    }

    private func requestAuthorizationIfNeeded(for normalizedPath: String, tool: AgentTool) async -> Bool {
        runPhaseTitle = "等待你处理权限"
        runPhaseDetail = "目标路径当前无权限，需要你授权后我再继续当前步骤"
        touch()

        let request = ApprovalRequest(
            id: UUID(),
            tool: tool,
            title: "需要你授权目标目录",
            summary: normalizedPath,
            detail: """
当前步骤需要访问这个绝对路径，但它不在当前工作区或已授权范围内。

点「继续授权」会直接授予它所在目录「\(authorizationDirectory(for: normalizedPath))」的读写权限，客户端随即自动续跑当前步骤，无需再手动选择目录。
""",
            confirmTitle: "继续授权",
            intent: .authorizePath(normalizedPath),
            change: nil
        )

        let approved = await requestApproval(request)
        guard approved else { return false }

        let granted = requestAuthorization(for: normalizedPath)
        if granted {
            runPhaseTitle = "权限已授予，继续执行"
            runPhaseDetail = "已拿到目标路径权限，正在继续未完成的工作"
            touch()
        } else {
            runPhaseTitle = "未授予目标路径权限"
            runPhaseDetail = "当前工具无法访问该路径，模型会看到真实失败原因"
            touch()
        }
        return granted
    }

    private func requestedPath(from invocation: ToolInvocation) -> String? {
        switch invocation.tool {
        case .skill:
            return nil
        case .readFile, .writeFile, .editFile, .listDir:
            return invocation.arguments["path"]?.stringValue
        case .search:
            return invocation.arguments["path"]?.stringValue ?? "."
        case .runCommand, .mcp, .spawnAgent, .assignTask:
            return nil
        }
    }

    /// 目标路径对应的授权目录：本身是目录就授权它自己，否则授权它所在目录。
    private func authorizationDirectory(for path: String) -> String {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if exists, isDirectory.boolValue {
            return path
        }
        return (path as NSString).deletingLastPathComponent
    }

    /// 直接用目标路径所在目录授权，不再弹系统目录选择面板：
    /// 默认就是「当前文件所在文件夹」，用户点一次「继续授权」即可续跑。
    private func requestAuthorization(for path: String) -> Bool {
        let targetDirectory = authorizationDirectory(for: path)
        guard targetDirectory.hasPrefix("/"), targetDirectory != "/" else { return false }

        addRuntimeAuthorizedURLs([URL(fileURLWithPath: targetDirectory)])
        return true
    }

    private func finishTool(runID: UUID, output: String, status: ToolRun.Status, change: FileChange?) {
        for index in transcript.indices {
            if case .tool(var run) = transcript[index].kind, run.id == runID {
                run.status = status
                run.output = output
                if let change { run.change = change }
                transcript[index].kind = .tool(run)
                return
            }
        }
        // 理论上不会走到这里：toolStarted 一定先于 toolFinished。
    }
}
