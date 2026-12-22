import AppKit
import Foundation
import Observation

/// 本地 MCP server 的生命周期管理器。
///
/// 负责把 `mcp.json` 里的配置变成一组运行中的子进程，并把每个 server 的状态
/// （Preparing / Ready / Error）暴露给界面。生命周期规则：
///   - 开关打开 = 拉起进程（进入 preparing，握手并发现工具后转 ready）；
///   - 开关关闭 = 终止进程并回到 disabled；
///   - 配置整体变化 = 停掉现有进程后按最新配置重建。
@MainActor
@Observable
final class MCPManager {

    private let store = MCPStore()

    /// 展示用的 server 列表（按 id 排序）。
    private(set) var servers: [MCPServerConfig] = []
    /// 每个 server 的当前状态。
    private(set) var states: [String: MCPServerState] = [:]
    /// 最近一次操作的错误提示（供界面顶部展示）。
    var lastError: String?

    private var configs: [String: MCPServerConfig] = [:]
    private var clients: [String: MCPClient] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    /// 每次启动/停止自增，让过期的启动任务不再回写状态。
    private var generations: [String: Int] = [:]

    /// 供 App 退出时同步终止全部子进程（与 MainActor 隔离状态解耦）。
    private let registry = ClientRegistry()

    init() {
        load()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.terminateAllNow()
        }
    }

    // MARK: - 查询

    func state(for id: String) -> MCPServerState { states[id] ?? .disabled }

    func isEnabled(_ id: String) -> Bool {
        switch state(for: id) {
        case .disabled: return false
        case .preparing, .ready, .error: return true
        }
    }

    // MARK: - Agent 集成

    /// 所有 ready server 的工具快照（带命名空间名与 inputSchema），供 agent 注册与生成 schema。
    func agentTools() -> [MCPAgentTool] {
        var result: [MCPAgentTool] = []
        for server in servers {
            guard case .ready(let tools) = state(for: server.id) else { continue }
            for tool in tools {
                result.append(
                    MCPAgentTool(
                        name: MCPToolName.make(serverID: server.id, tool: tool.name),
                        description: tool.description ?? "",
                        inputSchema: tool.inputSchema,
                        serverID: server.id,
                        toolName: tool.name
                    )
                )
            }
        }
        return result
    }

    /// 按命名空间名反查 server 与原始工具名。
    ///
    /// 用运行中的工具表逐个比对，而不是按 `__` 切分字符串——server id 与工具名都可能含下划线，
    /// 字符串解析会有歧义。
    func resolve(namespaced: String) -> (serverID: String, tool: String)? {
        for server in servers {
            guard case .ready(let tools) = state(for: server.id) else { continue }
            if let match = tools.first(where: {
                MCPToolName.make(serverID: server.id, tool: $0.name) == namespaced
            }) {
                return (server.id, match.name)
            }
        }
        return nil
    }

    /// 调用某个 server 的工具。server 必须处于 ready 状态。
    func callTool(serverID: String, tool: String, arguments: [String: Any]) async throws -> String {
        guard case .ready = state(for: serverID), let client = clients[serverID] else {
            throw MCPError.notRunning
        }
        return try await client.callTool(name: tool, arguments: arguments)
    }

    // MARK: - 开关

    func setEnabled(_ enabled: Bool, id: String) {
        guard let config = configs[id] else { return }
        try? store.setEnabled(enabled, id: id)
        if enabled {
            start(config)
        } else {
            stop(id: id)
        }
        lastError = nil
    }

    func retry(id: String) {
        guard let config = configs[id] else { return }
        try? store.setEnabled(true, id: id)
        start(config)
        lastError = nil
    }

    // MARK: - 增删

    /// 解析并合并一或多条 server 配置；返回新增/覆盖的 id。
    @discardableResult
    func addServers(fromText text: String) throws -> [String] {
        let entries = try MCPStore.parse(text)
        let ids = try store.merge(entries)
        resetAndLoad()
        return ids
    }

    func remove(id: String) {
        try? store.remove(id: id)
        stop(id: id)
        states[id] = nil
        configs[id] = nil
        generations[id] = nil
        servers = store.servers()
        lastError = nil
    }

    // MARK: - 配置文件

    func configText() -> String { store.configText() }

    func replaceConfig(with text: String) throws {
        try store.replaceAll(withText: text)
        resetAndLoad()
    }

    func revealConfigFile() {
        let path = MCPStore.globalPath
        // 文件还不存在时先落一个空配置，保证「在访达中显示」有目标。
        if !FileManager.default.fileExists(atPath: path) {
            try? MCPStore.write(MCPConfigFile(), to: path)
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: - 生命周期

    /// 从磁盘读取配置；对「已启用但尚未运行」的 server 拉起进程。
    private func load() {
        let list = store.servers()
        servers = list
        configs = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        for config in list where states[config.id] == nil {
            if store.isEnabled(config.id) {
                start(config)
            } else {
                states[config.id] = .disabled
            }
        }
    }

    /// 配置整体变化后的重建：停掉现有进程，再按最新配置重新加载。
    private func resetAndLoad() {
        for id in Array(clients.keys) { stop(id: id) }
        clients.removeAll()
        tasks.removeAll()
        states.removeAll()
        generations.removeAll()
        load()
    }

    private func start(_ config: MCPServerConfig) {
        let id = config.id
        generations[id] = (generations[id] ?? 0) + 1
        let generation = generations[id] ?? 0
        tasks[id]?.cancel()

        if let existing = clients[id] {
            clients[id] = nil
            registry.remove(id: id)
            Task { await existing.stop() }
        }

        states[id] = .preparing
        let client = MCPClient(config: config)
        clients[id] = client
        registry.set(client, id: id)

        tasks[id] = Task { [weak self] in
            do {
                _ = try await client.start()
                let tools = try await client.listTools()
                guard let self, self.generations[id] == generation else { return }
                self.states[id] = .ready(tools: tools)
            } catch {
                guard let self, self.generations[id] == generation else { return }
                self.clients[id] = nil
                self.registry.remove(id: id)
                self.states[id] = .error(Self.message(for: error))
            }
        }
    }

    private func stop(id: String) {
        generations[id] = (generations[id] ?? 0) + 1
        tasks[id]?.cancel()
        tasks[id] = nil
        if let client = clients[id] {
            clients[id] = nil
            registry.remove(id: id)
            Task { await client.stop() }
        }
        states[id] = .disabled
    }

    /// App 退出时的同步兜底：直接终止所有子进程。
    nonisolated func terminateAllNow() {
        registry.terminateAll()
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// 线程安全的 client 登记簿：让「App 退出时同步 kill」不必触碰 MainActor 状态。
private final class ClientRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [String: MCPClient] = [:]

    func set(_ client: MCPClient, id: String) {
        lock.lock(); defer { lock.unlock() }
        clients[id] = client
    }

    func remove(id: String) {
        lock.lock(); defer { lock.unlock() }
        clients[id] = nil
    }

    func terminateAll() {
        lock.lock()
        let all = Array(clients.values)
        clients.removeAll()
        lock.unlock()
        for client in all { client.terminateNow() }
    }
}
