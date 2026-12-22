import Foundation

// MARK: - 传输方式

/// MCP 的传输/来源分类。目前只实现本地 stdio，云端留作占位。
enum MCPTransport: String, CaseIterable, Identifiable, Sendable {
    case local
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "Local"
        case .cloud: return "Cloud"
        }
    }
}

// MARK: - 服务器状态

/// 一个本地 MCP server 的生命周期状态。
///
/// 本地 server 是一个独立子进程：从「开关打开」到「工具可用」之间有一段真实等待窗口
/// （spawn 进程 -> initialize 握手 -> tools/list 发现工具），所以必须显式建模，
/// 而不是用一个布尔值糊过去。界面上的状态 badge 就是它的可视化。
enum MCPServerState: Equatable, Sendable {
    /// 开关关闭，进程未运行。
    case disabled
    /// 已拉起进程，正在握手 / 发现工具，工具尚不可用。
    case preparing
    /// 握手完成，工具已注册，可供模型调用。
    case ready(tools: [MCPToolDescriptor])
    /// 启动失败 / 崩溃 / 超时 / 握手失败。
    case error(String)

    var tools: [MCPToolDescriptor] {
        if case .ready(let tools) = self { return tools }
        return []
    }

    /// 进程是否处于运行中（准备或就绪）。
    var isActive: Bool {
        switch self {
        case .preparing, .ready: return true
        case .disabled, .error: return false
        }
    }

    /// 展示用文案。
    var title: String {
        switch self {
        case .disabled: return "已停用"
        case .preparing: return "Preparing…"
        case .ready(let tools): return "Ready · \(tools.count) 个工具"
        case .error: return "Error"
        }
    }
}

// MARK: - 工具描述

/// 一个 MCP server 暴露出来的工具（对应 MCP 的 Tools primitive）。
///
/// `inputSchema` 原样保留 `tools/list` 返回的 JSON Schema，这样把它转成给模型看的
/// function 定义时不会丢失参数结构。
struct MCPToolDescriptor: Equatable, Sendable, Identifiable {
    var name: String
    var description: String?
    var inputSchema: JSONValue?

    var id: String { name }
}

// MARK: - Agent 集成

/// MCP 工具在 agent 里的命名空间工具：`mcp__<server>__<tool>`。
///
/// 模型侧的工具名与本地内置工具（`read_file` 等）处在同一命名空间，必须加前缀防冲突；
/// 反查时交给 `MCPManager` 用运行中的工具表匹配，避免 server id / 工具名里含下划线造成解析歧义。
enum MCPToolName {
    static let prefix = "mcp__"

    static func make(serverID: String, tool: String) -> String {
        "\(prefix)\(serverID)__\(tool)"
    }

    static func isNamespaced(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }
}

/// 一个 ready server 暴露的工具，连同命名空间名与 inputSchema，供 `AgentTools` 注册与生成 schema。
struct MCPAgentTool: Equatable, Sendable {
    /// 命名空间名：`mcp__<server>__<tool>`。
    var name: String
    var description: String
    var inputSchema: JSONValue?
    var serverID: String
    var toolName: String
}

// MARK: - 服务器配置

/// 一个本地 MCP server 的可执行配置。字段对齐通用 `mcpServers` 条目。
struct MCPServerConfig: Identifiable, Hashable, Sendable {
    /// 唯一键，同时也是 `mcpServers` 里的键名，用于展示与合并。
    var id: String
    /// 可执行文件：绝对路径或 PATH 中的命令（如 `npx`、`uvx`、`node`）。
    var command: String
    var args: [String]
    /// 透传给子进程的额外环境变量（如 `BRAVE_API_KEY`）。
    var env: [String: String]

    var displayName: String { id }

    /// 用于界面展示的启动命令行。
    var launchSummary: String {
        ([command] + args).joined(separator: " ")
    }
}

// MARK: - 持久化格式

/// 单条 server 条目，对应通用 `mcpServers` 配置里的一个对象。
/// 允许缺省 args / env，便于粘贴各家客户端现成配置时直接解析。
struct MCPServerEntry: Codable, Hashable, Sendable {
    var command: String
    var args: [String]?
    var env: [String: String]?
    /// 部分客户端会带 `"type": "stdio"`，这里保留以便无损转发。
    var type: String?

    init(command: String, args: [String]? = nil, env: [String: String]? = nil, type: String? = nil) {
        self.command = command
        self.args = args
        self.env = env
        self.type = type
    }
}

/// `mcp.json` 文件结构。
///
/// 刻意采用通用 `mcpServers` 的形状：`mcpServers` 这一段可与其他客户端（Claude Desktop、
/// Cursor、Trae）互相复制粘贴，Hawk 额外用同级的 `disabled`（开关）记录 Hawk 侧的状态，
/// 不影响互导。
struct MCPConfigFile: Codable, Sendable {
    var version: Int
    /// 被用户关闭的 server id。缺省即视为启用。
    var disabled: [String]?
    var mcpServers: [String: MCPServerEntry]

    init(
        version: Int = 1,
        disabled: [String]? = nil,
        mcpServers: [String: MCPServerEntry] = [:]
    ) {
        self.version = version
        self.disabled = disabled
        self.mcpServers = mcpServers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        disabled = try container.decodeIfPresent([String].self, forKey: .disabled)
        mcpServers = try container.decodeIfPresent([String: MCPServerEntry].self, forKey: .mcpServers) ?? [:]
    }
}

// MARK: - 握手结果

/// 一次 `initialize` 握手返回的服务器信息。
struct MCPHandshake: Sendable {
    var serverName: String?
    var serverVersion: String?
    var protocolVersion: String?
}

// MARK: - 错误

/// 本地 MCP 客户端可能抛出的错误，均带可读文案，便于直接上抛到界面。
enum MCPError: LocalizedError {
    case alreadyRunning
    case notRunning
    case launchFailed(String)
    case io(String)
    case timeout
    case stopped
    case rpc(String)
    case terminated(String)

    var errorDescription: String? {
        switch self {
        case .alreadyRunning: return "该 server 已在运行"
        case .notRunning: return "server 未启动"
        case .launchFailed(let detail): return "启动失败：\(detail)"
        case .io(let detail): return "通信失败：\(detail)"
        case .timeout: return "请求超时（未在限定时间内收到响应）"
        case .stopped: return "server 已被停止"
        case .rpc(let message): return "服务器返回错误：\(message)"
        case .terminated(let detail): return detail.isEmpty ? "server 进程已退出" : "server 进程已退出：\(detail)"
        }
    }
}
