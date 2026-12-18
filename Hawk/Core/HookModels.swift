import Foundation

// MARK: - 事件

/// Hook 触发的生命周期节点。
///
/// 只暴露「任务终结」两个确定性节点：一次任务要么跑完、要么失败，必定经过这里。
/// 这类节点不需要模型参与判断，正是 Hook 最适合承接的「确定性义务」。
enum HookEvent: String, Codable, CaseIterable, Identifiable, Sendable {
    case taskCompleted = "TaskCompleted"
    case taskFailed = "TaskFailed"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .taskCompleted: return "任务完成"
        case .taskFailed: return "任务失败"
        }
    }
}

// MARK: - 作用域与来源

/// Hook 配置的作用域。全局对所有项目生效，项目只对当前工作区生效。
enum HookScope: String, CaseIterable, Identifiable, Sendable {
    case global
    case project

    var id: String { rawValue }

    var title: String {
        switch self {
        case .global: return "全局"
        case .project: return "项目"
        }
    }
}

/// 一条 Hook 最终定义的来源，用于在界面上标注「这条是谁定义的」。
enum HookOrigin: String, Sendable {
    case builtin
    case global
    case project

    var title: String {
        switch self {
        case .builtin: return "内置"
        case .global: return "全局"
        case .project: return "项目"
        }
    }
}

// MARK: - 配置

/// 单条 Hook 定义，字段对齐 Trae / Claude Code 的 hooks 配置。
struct HookDefinition: Codable, Identifiable, Hashable, Sendable {
    /// 稳定 ID，是合并与开关的唯一键。同一 ID 在内层作用域出现即覆盖外层定义。
    var id: String
    var description: String?
    /// 交给 `/bin/sh -c` 执行的命令；事件负载通过 stdin(JSON) 与环境变量传入。
    var command: String
    /// 超时时间（秒），缺省 10 秒。
    var timeout: Double?
    /// 内置原生 Hook 的类型标记。目前仅 "notify"：由 Hawk 应用自身发系统通知，
    /// 因而带应用图标、系统默认提示音，文本也不经过 shell（不会乱码）。
    var native: String? = nil

    var displayName: String {
        let trimmed = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    var resolvedTimeout: Double { timeout ?? 10 }

    /// 展示用文案：原生 Hook 没有 shell 命令，给一句人话描述。
    var displayCommand: String {
        switch native {
        case "notify": return "系统通知 · 应用图标 · 默认提示音"
        default: return command
        }
    }
}

/// Hook 配置文件。内置文件与用户文件共用同一格式，便于同一套读写与合并逻辑。
struct HookConfig: Codable, Sendable {
    var version: Int
    /// 被用户关闭的 Hook ID。内置定义只读不可改，因此开关状态统一记录在这里。
    var disabled: [String]?
    /// 事件名 -> Hook 列表。
    var hooks: [String: [HookDefinition]]

    init(version: Int = 1, disabled: [String]? = nil, hooks: [String: [HookDefinition]] = [:]) {
        self.version = version
        self.disabled = disabled
        self.hooks = hooks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        disabled = try container.decodeIfPresent([String].self, forKey: .disabled)
        hooks = try container.decodeIfPresent([String: [HookDefinition]].self, forKey: .hooks) ?? [:]
    }
}

/// 合并后真正参与运行的一条 Hook。
struct ResolvedHook: Identifiable, Hashable, Sendable {
    var id: String
    var event: HookEvent
    var definition: HookDefinition
    var origin: HookOrigin
    var isEnabled: Bool

    /// 内置 Hook 的定义在 App Bundle 里，用户只能开关、不能编辑。
    var isEditable: Bool { origin != .builtin }
}

// MARK: - 事件负载

/// 传给 Hook 的事件负载：既整体以 JSON 写入 stdin，也拆成环境变量方便 shell 直接引用。
struct HookPayload: Codable, Sendable {
    var event: String
    var sessionID: String
    var workspace: String
    var model: String
    var summary: String
    var error: String?
    var timestamp: String

    enum CodingKeys: String, CodingKey {
        case event
        case sessionID = "session_id"
        case workspace
        case model
        case summary
        case error
        case timestamp
    }
}

// MARK: - 执行记录

/// 一次 Hook 执行的结果，供「查看执行日志」回溯。
struct HookExecutionRecord: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var hookID: String
    var event: String
    var origin: String
    var command: String
    var startedAt: Date
    var duration: Double
    var exitCode: Int32?
    var output: String
    var timedOut: Bool
    var sandboxed: Bool

    var succeeded: Bool { !timedOut && exitCode == 0 }
}
