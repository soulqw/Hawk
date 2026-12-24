import Foundation
import UniformTypeIdentifiers

// MARK: - 任意 JSON 值

/// 工具参数是模型自由生成的 JSON，用这个枚举承载，避免 `Any` 带来的并发与类型问题。
///
/// 刻意不走 `Codable` 的自动合成：Swift 的 `JSONDecoder` 在 Bool / Number 之间存在桥接歧义
/// （`true` 与 `1` 都可能被解成同一个 NSNumber），这里统一经 `JSONSerialization` 处理。
enum JSONValue: Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    // MARK: 解析

    static func parse(_ text: String) -> JSONValue? {
        guard let data = text.data(using: .utf8) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return from(object)
    }

    static func from(_ any: Any) -> JSONValue {
        switch any {
        case is NSNull:
            return .null
        case let value as String:
            return .string(value)
        case let value as NSNumber:
            // 必须用 CFTypeID 区分，否则布尔值会被当成数字
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                return .bool(value.boolValue)
            }
            return .number(value.doubleValue)
        case let value as [Any]:
            return .array(value.map(JSONValue.from))
        case let value as [String: Any]:
            return .object(value.mapValues(JSONValue.from))
        default:
            return .null
        }
    }

    // MARK: 访问

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .number(let value): return Int(value)
        case .string(let value): return Int(value)
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value != 0
        case .string(let value): return Bool(value)
        default: return nil
        }
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    // MARK: 输出

    /// 转回 `Any`，供 `JSONSerialization` 编码请求体使用。
    var anyValue: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        case .array(let value): return value.map(\.anyValue)
        case .object(let value): return value.mapValues(\.anyValue)
        }
    }

    /// 紧凑的单行 JSON，用于展示与回灌。
    var compactText: String {
        guard let data = try? JSONSerialization.data(withJSONObject: anyValue, options: [.sortedKeys, .fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// 展开的多行 JSON，用于详情面板。
    var prettyText: String {
        guard let data = try? JSONSerialization.data(withJSONObject: anyValue, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else {
            return compactText
        }
        return text
    }
}

// MARK: - 工具调用方言

/// 本地模型分两类，必须用不同「方言」回灌历史，否则模型会退化甚至返回空响应。
enum ToolDialect: String, CaseIterable, Sendable, Identifiable {
    case auto
    case native
    case text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动识别"
        case .native: return "结构化 (native)"
        case .text: return "纯文本 (text)"
        }
    }

    var explanation: String {
        switch self {
        case .auto:
            return "按模型每轮的实际返回自动选择方言，兼容性最好。"
        case .native:
            return "模型返回结构化 tool_calls，用 role=tool 回灌。绝大多数新模型属于这类。"
        case .text:
            return "模型把调用写成 JSON 文本，保留 assistant 原文并用 role=user 回灌结果。"
        }
    }
}

// MARK: - 工具定义

enum AgentTool: String, CaseIterable, Sendable, Identifiable, Codable {
    case skill = "skill"
    case listDir = "list_dir"
    case readFile = "read_file"
    case editFile = "edit_file"
    case writeFile = "write_file"
    case search = "search"
    case runCommand = "run_cmd"
    /// 外部 MCP server 工具的承载项：真实工具名（`mcp__<server>__<tool>`）随
    /// `ToolInvocation.rawToolName` 一起传递。
    case mcp = "mcp"
    /// 在当前会话下创建一个子 Agent（Manager 专属）。
    case spawnAgent = "spawn_agent"
    /// 把一个任务派发给指定子 Agent 并等它汇总（Manager 专属）。
    case assignTask = "assign_task"

    var id: String { rawValue }

    /// 会改变磁盘状态的工具，需要走审批与 diff 预览。
    var isMutating: Bool {
        switch self {
        case .writeFile, .editFile, .runCommand, .mcp: return true
        case .skill, .listDir, .readFile, .search, .spawnAgent, .assignTask: return false
        }
    }

    /// Manager 专属的编排工具：子 Agent 不再持有，保证编排深度为 1。
    var isOrchestration: Bool {
        switch self {
        case .spawnAgent, .assignTask: return true
        default: return false
        }
    }

    var displayName: String {
        switch self {
        case .skill: return "加载 Skill"
        case .listDir: return "列目录"
        case .readFile: return "读文件"
        case .editFile: return "改动代码"
        case .writeFile: return "写入文件"
        case .search: return "搜索"
        case .runCommand: return "执行命令"
        case .mcp: return "MCP 工具"
        case .spawnAgent: return "创建子 Agent"
        case .assignTask: return "派发任务"
        }
    }

    var symbolName: String {
        switch self {
        case .skill: return "sparkles"
        case .listDir: return "folder"
        case .readFile: return "doc.text"
        case .editFile: return "pencil.and.outline"
        case .writeFile: return "square.and.arrow.down"
        case .search: return "magnifyingglass"
        case .runCommand: return "terminal"
        case .mcp: return "puzzlepiece.extension"
        case .spawnAgent: return "person.badge.plus"
        case .assignTask: return "paperplane"
        }
    }
}

/// 一次工具调用（模型发起）。
struct ToolInvocation: Identifiable, Equatable, Sendable {
    var id: String
    var tool: AgentTool
    var arguments: JSONValue
    /// MCP 工具的真实命名空间名（`mcp__<server>__<tool>`）；内置工具为 nil。
    var rawToolName: String? = nil

    var argumentsText: String { arguments.compactText }

    /// 一行摘要，给卡片标题用。
    var summary: String {
        switch tool {
        case .skill:
            return arguments["id"]?.stringValue ?? ""
        case .readFile, .writeFile, .editFile:
            return arguments["path"]?.stringValue ?? ""
        case .listDir:
            return arguments["path"]?.stringValue ?? "."
        case .search:
            return arguments["pattern"]?.stringValue ?? ""
        case .runCommand:
            return arguments["command"]?.stringValue ?? ""
        case .mcp:
            return rawToolName ?? ""
        case .spawnAgent:
            return arguments["name"]?.stringValue ?? ""
        case .assignTask:
            return arguments["agent"]?.stringValue ?? ""
        }
    }
}

/// 已发现并解析的 Skill。模型只通过稳定 ID 选择，不能向加载器传入任意路径。
struct RegisteredSkill: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let path: String
    let source: String
    let summary: String
    let content: String
    let instructions: String
    let supportingFiles: [String]

    var toolOutput: String {
        let files = supportingFiles.isEmpty
            ? "辅助文件：无"
            : "辅助文件（相对基础目录）：\n" + supportingFiles.map { "- \($0)" }.joined(separator: "\n")
        return """
        Skill 已加载。
        ID：\(id)
        名称：\(name)
        基础目录：\(path)

        --- SKILL.md 正文开始 ---
        \(instructions)
        --- SKILL.md 正文结束 ---

        \(files)
        """
    }
}

/// 一次工具调用的执行记录（用于展示）。
struct ToolRun: Identifiable, Equatable, Sendable, Codable {
    enum Status: Equatable, Sendable, Codable {
        case running
        case waitingApproval
        case succeeded
        case failed
        case denied

        var label: String {
            switch self {
            case .running: return "执行中"
            case .waitingApproval: return "等待确认"
            case .succeeded: return "完成"
            case .failed: return "失败"
            case .denied: return "被拒绝"
            }
        }

        var symbolName: String {
            switch self {
            case .running: return "arrow.triangle.2.circlepath"
            case .waitingApproval: return "hand.raised"
            case .succeeded: return "checkmark.circle.fill"
            case .failed: return "xmark.octagon.fill"
            case .denied: return "shield.lefthalf.filled"
            }
        }
    }

    var id: UUID = UUID()
    var tool: AgentTool
    var argumentsText: String
    var summary: String
    var status: Status = .running
    var output: String = ""
    var change: FileChange?
}

/// 一次文件改动的前后对照，用于 diff 预览。
struct FileChange: Equatable, Sendable, Codable {
    var path: String
    var before: String
    var after: String
    var isNewFile: Bool

    /// 简单的逐行变更统计，给卡片显示 +n / -n。
    var addedLines: Int { diffLines.filter { $0.kind == .inserted }.count }
    var removedLines: Int { diffLines.filter { $0.kind == .removed }.count }

    var diffLines: [DiffLine] { DiffEngine.lines(before: before, after: after) }
}

struct DiffLine: Identifiable, Equatable, Sendable, Codable {
    enum Kind: Equatable, Sendable, Codable { case context, inserted, removed }
    var id = UUID()
    var kind: Kind
    var text: String
    var oldNumber: Int?
    var newNumber: Int?
}

// MARK: - 对话记录

/// 发给模型的 assistant 侧工具调用。
struct ToolCallRecord: Equatable, Sendable {
    var id: String
    var name: String
    var argumentsJSON: String
}

// MARK: - 多模态附件

/// 附件模态。新增模态时只需在两处登记：`classify` 的分类规则与
/// `ChatAttachment.wirePart` 的请求片段，其余链路（预判、展示、发送）自动生效。
enum AttachmentKind: String, Codable, Sendable, CaseIterable {
    case image
    case audio
    case video
    case text
    case other

    /// 服务 `/models` 里 `input_modalities` 使用的模态名。
    var modalityName: String {
        switch self {
        case .image: return "image"
        case .audio: return "audio"
        case .video: return "video"
        case .text: return "text"
        case .other: return "file"
        }
    }

    /// 依据文件真实类型判定模态：优先系统识别的 UTType，其次扩展名，最后归为 other。
    static func classify(url: URL) -> AttachmentKind {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return .other }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .text) { return .text }
        return .other
    }
}

/// 一条多模态附件。既随请求内联给模型，也用于会话里展示缩略图。
/// `data` 是原始字节（base64，发送用）；`thumbnail` 是小尺寸预览（落盘展示用）。
struct ChatAttachment: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var kind: AttachmentKind
    var mimeType: String
    var name: String
    var data: String?
    var thumbnail: String?

    /// 转成 OpenAI 兼容的 content part；协议暂不支持的模态返回 nil（调用方已做前置预判）。
    var wirePart: [String: Any]? {
        guard let data, !data.isEmpty else { return nil }
        switch kind {
        case .image:
            return ["type": "image_url", "image_url": ["url": "data:\(mimeType);base64,\(data)"]]
        case .audio, .video, .text, .other:
            return nil
        }
    }

    /// 落盘态副本：丢弃原始字节，只留展示所需信息，避免会话文件被原图撑大。
    var displayOnly: ChatAttachment {
        ChatAttachment(id: id, kind: kind, mimeType: mimeType, name: name, data: nil, thumbnail: thumbnail)
    }
}

/// 一条会话消息，既用于展示也用于构造请求体。
struct ChatMessage: Equatable, Sendable {
    var role: String
    var content: String
    var toolCalls: [ToolCallRecord] = []
    var toolCallID: String?
    /// 思考模式（如 DeepSeek）返回的推理内容。带 tools 的请求必须原样回传，否则 400。
    var reasoningContent: String? = nil
    /// 多模态附件；非空时 `content` 会以数组形式（text + image_url…）发出。
    var attachments: [ChatAttachment] = []

    static func system(_ text: String) -> ChatMessage { ChatMessage(role: "system", content: text) }
    static func user(_ text: String, attachments: [ChatAttachment] = []) -> ChatMessage {
        ChatMessage(role: "user", content: text, attachments: attachments)
    }
    static func assistant(
        _ text: String,
        toolCalls: [ToolCallRecord] = [],
        reasoning: String? = nil
    ) -> ChatMessage {
        ChatMessage(role: "assistant", content: text, toolCalls: toolCalls, reasoningContent: reasoning)
    }
    static func toolResult(_ text: String, callID: String) -> ChatMessage {
        ChatMessage(role: "tool", content: text, toolCallID: callID)
    }

    var wireValue: [String: Any] {
        var value: [String: Any] = ["role": role]
        let parts = attachments.compactMap(\.wirePart)
        if parts.isEmpty {
            value["content"] = content
        } else {
            // 纯文本仍用字符串，带附件才升级为多段数组，兼容不支持多模态的服务。
            var contentParts: [[String: Any]] = []
            if !content.isEmpty {
                contentParts.append(["type": "text", "text": content])
            }
            contentParts.append(contentsOf: parts)
            value["content"] = contentParts
        }
        if let reasoningContent {
            value["reasoning_content"] = reasoningContent
        }
        if !toolCalls.isEmpty {
            value["tool_calls"] = toolCalls.map { call -> [String: Any] in
                [
                    "id": call.id,
                    "type": "function",
                    "function": ["name": call.name, "arguments": call.argumentsJSON],
                ]
            }
        }
        if let toolCallID {
            value["tool_call_id"] = toolCallID
        }
        return value
    }
}

// MARK: - 展示用转录

/// 界面上的一行记录。
struct TranscriptItem: Identifiable, Equatable, Sendable, Codable {
    enum Kind: Equatable, Sendable, Codable {
        case user(String)
        case assistant(String)
        case thinking(String)
        case tool(ToolRun)
        case notice(String)
        case error(String)
        case summary(String)
    }

    var id = UUID()
    var kind: Kind
    var createdAt = Date()
    /// 本轮用户消息携带的多模态附件（仅展示信息，不含原始字节）。
    var attachments: [ChatAttachment] = []

    init(kind: Kind, attachments: [ChatAttachment] = []) {
        self.kind = kind
        self.attachments = attachments
    }

    /// 旧会话没有 `attachments` 字段，这里按缺省处理，避免历史记录解码失败。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decode(Kind.self, forKey: .kind)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        attachments = try container.decodeIfPresent([ChatAttachment].self, forKey: .attachments) ?? []
    }

    static func user(_ text: String, attachments: [ChatAttachment] = []) -> TranscriptItem {
        TranscriptItem(kind: .user(text), attachments: attachments)
    }
    static func assistant(_ text: String) -> TranscriptItem { TranscriptItem(kind: .assistant(text)) }
    static func notice(_ text: String) -> TranscriptItem { TranscriptItem(kind: .notice(text)) }
    static func error(_ text: String) -> TranscriptItem { TranscriptItem(kind: .error(text)) }
    static func summary(_ text: String) -> TranscriptItem { TranscriptItem(kind: .summary(text)) }
    static func tool(_ run: ToolRun) -> TranscriptItem { TranscriptItem(kind: .tool(run)) }

    /// 用于构造多轮上下文的纯文本。工具条目属于内部细节，不进入对话历史。
    var dialogueText: String? {
        switch kind {
        case .user(let text), .summary(let text):
            return text
        default:
            return nil
        }
    }
}

// MARK: - 子 Agent

/// 子 Agent 的生命周期状态。对用户只呈现两态：空闲 / 忙碌。
enum AgentStatus: String, Codable, Sendable {
    case idle
    case busy

    var label: String {
        switch self {
        case .idle: return "空闲"
        case .busy: return "忙碌"
        }
    }

    /// 空闲用空心圈；忙碌交给调用方渲染成黄色 loading（这里只给静态兜底图标）。
    var symbolName: String {
        switch self {
        case .idle: return "circle"
        case .busy: return "circle.dotted"
        }
    }

    /// 兼容旧数据：早期版本落盘过 working / blocked / done / error，统一归并为两态。
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case AgentStatus.busy.rawValue, "working": self = .busy
        default: self = .idle
        }
    }
}

/// 会话下的一个子 Agent。scope 仅限于所属会话，拥有独立上下文与转录。
///
/// Manager（主会话）不进这个列表，它对应 `ConversationSession` 本身（`items`）。
/// 每个子 Agent 用独立的 `AgentEngine` 运行循环，`parentID == nil` 表示直接归 manager 管。
struct SessionAgent: Identifiable, Equatable, Sendable, Codable {
    var id: UUID
    var name: String
    /// 角色简报：创建时由 manager 指定，作为子 Agent 的系统提示背景。
    var role: String
    /// 该子 Agent 使用的模型；空串表示沿用会话默认模型。
    var model: String
    var status: AgentStatus
    /// 该子 Agent 自己的转录（独立上下文）。
    var items: [TranscriptItem]
    /// 该子 Agent 的引擎上下文（运行期状态，不落盘）。
    var messages: [ChatMessage] = []

    init(
        id: UUID = UUID(),
        name: String,
        role: String = "",
        model: String = "",
        status: AgentStatus = .idle,
        items: [TranscriptItem] = []
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.model = model
        self.status = status
        self.items = items
    }

    /// `messages` 是运行期上下文，不落盘。
    enum CodingKeys: String, CodingKey {
        case id, name, role, model, status, items
    }
}

// MARK: - 会话

/// 一次会话：聊天记录 + 完整执行日志，整体落盘，便于回溯。
///
/// Manager 即会话本身（`items` 是 manager 的转录）；`agents` 保存挂在本会话下的子 Agent。
struct ConversationSession: Identifiable, Equatable, Sendable, Codable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var workspacePath: String
    var items: [TranscriptItem]
    /// 本会话下的子 Agent（不含 manager）。
    var agents: [SessionAgent]
    /// 本会话持久化的授权路径（上传附件、手动「继续授权」授予的目录）。
    /// 落盘保存，跨轮次、跨子 Agent 长期有效，直到用户显式移除。
    var authorizedPaths: [AuthorizedItem]
    /// 被摘要压缩折叠掉的更早历史所对应的滚动摘要（Part B 上下文压缩）。
    var historySummary: String
    /// 已经折叠进 `historySummary` 的历史轮数；`contextHistory` 会跳过这些轮次，避免重复带入。
    var summarizedTurnCount: Int

    init(id: UUID = UUID(), title: String = "新会话", workspacePath: String = "") {
        self.id = id
        self.title = title
        self.createdAt = Date()
        self.updatedAt = Date()
        self.workspacePath = workspacePath
        self.items = []
        self.agents = []
        self.authorizedPaths = []
        self.historySummary = ""
        self.summarizedTurnCount = 0
    }

    /// 旧会话没有 `agents` / `authorizedPaths` / 摘要字段，这里按缺省处理，避免历史记录解码失败。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        workspacePath = try container.decode(String.self, forKey: .workspacePath)
        items = try container.decodeIfPresent([TranscriptItem].self, forKey: .items) ?? []
        agents = try container.decodeIfPresent([SessionAgent].self, forKey: .agents) ?? []
        authorizedPaths = try container.decodeIfPresent([AuthorizedItem].self, forKey: .authorizedPaths) ?? []
        historySummary = try container.decodeIfPresent(String.self, forKey: .historySummary) ?? ""
        summarizedTurnCount = try container.decodeIfPresent(Int.self, forKey: .summarizedTurnCount) ?? 0
    }

    /// 会话中已完成的任务轮数（用户输入条数）。
    var turnCount: Int {
        items.reduce(0) { partial, item in
            if case .user(_) = item.kind { return partial + 1 }
            return partial
        }
    }

    var characterCount: Int {
        items.reduce(0) { $0 + ($1.dialogueText?.count ?? 0) }
    }
}

// MARK: - Agent 事件

/// Agent 主循环向外抛出的事件流。
enum AgentEvent: Sendable {
    case stepStarted(index: Int, total: Int)
    case assistantDelta(String)
    case assistantMessage(String)
    case notice(String)
    case toolStarted(ToolRun)
    case toolFinished(runID: UUID, output: String, status: ToolRun.Status, change: FileChange?)
    case finished(String)
    case failed(String)
}

/// 工具执行结果。
struct ToolExecutionResult: Sendable {
    var output: String
    var status: ToolRun.Status
    var change: FileChange?

    static func ok(_ output: String, change: FileChange? = nil) -> ToolExecutionResult {
        ToolExecutionResult(output: output, status: .succeeded, change: change)
    }

    static let denied = ToolExecutionResult(output: "", status: .denied, change: nil)

    static func failure(_ output: String) -> ToolExecutionResult {
        ToolExecutionResult(output: output, status: .failed, change: nil)
    }
}

/// 一次运行用到的全部参数快照（不可变，可安全跨线程传递）。
struct AgentRunConfig: Sendable {
    var workspacePath: String
    var dialect: ToolDialect = .auto
    var maxSteps: Int = 25
    var temperature: Double = 0.1
    var timeout: TimeInterval = 300
    var allowWrite: Bool = true
    var requireApproval: Bool = true
    var extraAllowedCommands: [String] = []
    var extraDangerousPatterns: [String] = []
}

// MARK: - 服务返回的模型条目

/// `/models` 返回的单个模型。`id` 用于请求，`title`/`badge` 仅用于展示，
/// 这样既能保住服务给的展示名（如 DeepSeek-V4.1-Flash），也保留版本号（如 1214）。
struct RemoteModel: Identifiable, Hashable, Sendable {
    /// 请求时使用的模型名，如 `deepseek-flash`。
    var id: String
    /// 展示名，如 `DeepSeek-V4.1-Flash`；服务未提供时回退为 `id`。
    var title: String
    /// 版本/标签后缀，如 `1214`；没有则隐藏。
    var badge: String?
    /// 服务声明的输入模态（如 `["text","image"]`）；未声明时按纯文本处理。
    var inputModalities: [String] = ["text"]

    init(id: String, title: String? = nil, badge: String? = nil, inputModalities: [String] = ["text"]) {
        self.id = id
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = trimmed.isEmpty ? id : trimmed
        let tag = badge?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.badge = tag.isEmpty ? nil : tag
        self.inputModalities = inputModalities
    }

    /// 是否声明支持某模态输入。
    func supports(_ kind: AttachmentKind) -> Bool {
        inputModalities.contains(kind.modalityName)
    }
}

// MARK: - 推理服务预设

struct ProviderPreset: Identifiable, Sendable, Hashable {
    var id: String
    var name: String
    var baseURL: String
    var apiKey: String
    /// 切换到该预设时建议填入的模型名（空串表示不自动设置，由用户手动填或刷新列表后选）。
    var defaultModel: String

    static let all: [ProviderPreset] = [
        // 本地服务
        ProviderPreset(id: "ollama", name: "Ollama", baseURL: "http://localhost:11434/v1", apiKey: "ollama", defaultModel: "qwen2.5-coder:14b"),
        ProviderPreset(id: "lmstudio", name: "LM Studio", baseURL: "http://localhost:1234/v1", apiKey: "lm-studio", defaultModel: ""),
        ProviderPreset(id: "llamacpp", name: "llama.cpp", baseURL: "http://localhost:8080/v1", apiKey: "none", defaultModel: ""),
        ProviderPreset(id: "vllm", name: "vLLM", baseURL: "http://localhost:8000/v1", apiKey: "none", defaultModel: ""),

        // 云端订阅服务（均提供 OpenAI 兼容接口）
        ProviderPreset(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", apiKey: "", defaultModel: "gpt-4o"),
        ProviderPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", apiKey: "", defaultModel: "deepseek-chat"),
        ProviderPreset(id: "groq", name: "Groq", baseURL: "https://api.groq.com/openai/v1", apiKey: "", defaultModel: "llama-3.3-70b-versatile"),
        ProviderPreset(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", apiKey: "", defaultModel: "openrouter/auto"),
        ProviderPreset(id: "moonshot", name: "Moonshot / Kimi", baseURL: "https://api.moonshot.cn/v1", apiKey: "", defaultModel: "moonshot-v1-8k"),
        ProviderPreset(id: "qwen", name: "Qwen / 通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", apiKey: "", defaultModel: "qwen-plus"),
        ProviderPreset(id: "zhipu", name: "Zhipu / GLM", baseURL: "https://open.bigmodel.cn/api/paas/v4", apiKey: "", defaultModel: "glm-4-flash"),
        ProviderPreset(id: "siliconflow", name: "SiliconFlow", baseURL: "https://api.siliconflow.cn/v1", apiKey: "", defaultModel: "Qwen/Qwen2.5-72B-Instruct"),
        ProviderPreset(id: "together", name: "Together AI", baseURL: "https://api.together.xyz/v1", apiKey: "", defaultModel: "meta-llama/Llama-3.3-70B-Instruct-Turbo"),

        // 兜底
        ProviderPreset(id: "custom", name: "自定义 / 云端", baseURL: "http://localhost:11434/v1", apiKey: "none", defaultModel: ""),
    ]

    static func preset(for id: String) -> ProviderPreset {
        all.first { $0.id == id } ?? all.first { $0.id == "custom" } ?? all[all.count - 1]
    }
}

// MARK: - 错误

enum AgentError: LocalizedError {
    case missingWorkspace
    case badURL(String)
    case http(status: Int, body: String)
    case transport(String)
    case emptyResponse
    case maxStepsReached(Int)

    var errorDescription: String? {
        switch self {
        case .missingWorkspace:
            return "还没有选择工作区文件夹"
        case .badURL(let url):
            return "服务地址无效：\(url)"
        case .http(let status, let body):
            return "模型服务返回 HTTP \(status)：\(body)"
        case .transport(let message):
            return "无法连接模型服务：\(message)"
        case .emptyResponse:
            return "模型连续返回空响应"
        case .maxStepsReached(let steps):
            return "已达到最大步数 \(steps)，任务中止"
        }
    }
}
