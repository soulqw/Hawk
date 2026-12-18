import Foundation

/// Hook 配置的读取、保存与合并。
///
/// 三层结构，内层覆盖外层：
///   1. 内置 —— App Bundle 里的只读配置，用户不可见；
///   2. 全局用户 —— `Application Support/Hawk/hooks.json`；
///   3. 项目用户 —— `{workspace}/.hawk/hooks.json`。
///
/// 合并以稳定 `id` 为键：同 ID 覆盖定义并保留原位置（用户优先），新 ID 追加。
/// 开关状态单独用 `disabled` 列表表达，所以内置 Hook 也能被关掉而无需改动定义。
struct HookStore: Sendable {
    var workspacePath: String

    init(workspacePath: String) {
        self.workspacePath = workspacePath
    }

    // MARK: - 路径

    static var supportRoot: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.path
    }

    static var globalPath: String {
        (supportRoot as NSString).appendingPathComponent("Hawk/hooks.json")
    }

    static var logPath: String {
        (supportRoot as NSString).appendingPathComponent("Hawk/hooks-log.json")
    }

    var projectPath: String {
        (workspacePath as NSString).appendingPathComponent(".hawk/hooks.json")
    }

    func path(for scope: HookScope) -> String {
        scope == .global ? Self.globalPath : projectPath
    }

    /// 项目作用域需要先选择工作区，否则没有地方落盘。
    var hasProjectScope: Bool {
        !workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 内置配置

    /// 内置配置来自 App Bundle，只读，进程内缓存一次即可。
    static let builtin: HookConfig = {
        guard let url = Bundle.main.url(forResource: "builtin-hooks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(HookConfig.self, from: data) else {
            return HookConfig()
        }
        return config
    }()

    // MARK: - 读写用户配置

    func load(_ scope: HookScope) -> HookConfig {
        Self.decode(at: path(for: scope))
    }

    private static func decode(at path: String) -> HookConfig {
        guard let data = FileManager.default.contents(atPath: path),
              let config = try? JSONDecoder().decode(HookConfig.self, from: data) else {
            return HookConfig()
        }
        return config
    }

    static func write(_ config: HookConfig, to path: String) throws {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// 校验一份配置文本是否可用，返回错误说明；返回 nil 表示合法。
    /// 空白文本也视为合法——它表示清空该作用域的全部自定义 Hook。
    static func validateConfigText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8) else { return "无法识别的文本编码" }
        do {
            _ = try JSONSerialization.jsonObject(with: data)
        } catch {
            return "JSON 语法错误：\(error.localizedDescription)"
        }
        do {
            _ = try JSONDecoder().decode(HookConfig.self, from: data)
        } catch {
            return "配置结构不合法：\(error.localizedDescription)"
        }
        return nil
    }

    // MARK: - 合并

    /// 把三层配置合并成最终生效的 Hook 列表。
    func resolved() -> [ResolvedHook] {
        let builtin = Self.builtin
        let global = load(.global)
        let project = hasProjectScope ? load(.project) : HookConfig()

        var entries: [Entry] = []
        var indexByKey: [String: Int] = [:]

        func apply(_ config: HookConfig, origin: HookOrigin) {
            for event in HookEvent.allCases {
                for definition in config.hooks[event.rawValue] ?? [] {
                    let key = "\(event.rawValue)::\(definition.id)"
                    if let index = indexByKey[key] {
                        entries[index].definition = definition
                        entries[index].origin = origin
                    } else {
                        indexByKey[key] = entries.count
                        entries.append(Entry(event: event, definition: definition, origin: origin))
                    }
                }
            }
        }

        apply(builtin, origin: .builtin)
        apply(global, origin: .global)
        apply(project, origin: .project)

        // 任一作用域关掉即视为关闭，避免「项目偷偷打开全局已禁用的 Hook」。
        var disabled = Set(builtin.disabled ?? [])
        disabled.formUnion(global.disabled ?? [])
        disabled.formUnion(project.disabled ?? [])

        return entries.map { entry in
            ResolvedHook(
                id: entry.definition.id,
                event: entry.event,
                definition: entry.definition,
                origin: entry.origin,
                isEnabled: !disabled.contains(entry.definition.id)
            )
        }
    }

    func enabledHooks(for event: HookEvent) -> [ResolvedHook] {
        resolved().filter { $0.event == event && $0.isEnabled }
    }

    private struct Entry {
        var event: HookEvent
        var definition: HookDefinition
        var origin: HookOrigin
    }

    // MARK: - 编辑

    /// 新增或更新某作用域下的一条 Hook。空 `previousID` 表示新增。
    func upsert(_ definition: HookDefinition, event: HookEvent, scope: HookScope, replacing previousID: String?) throws {
        var config = load(scope)
        var list = config.hooks[event.rawValue] ?? []

        if let previousID, let index = list.firstIndex(where: { $0.id == previousID }) {
            list[index] = definition
        } else if let index = list.firstIndex(where: { $0.id == definition.id }) {
            list[index] = definition
        } else {
            list.append(definition)
        }

        config.hooks[event.rawValue] = list
        // 定义变了，之前可能存在的禁用记录按新 ID 重新对齐：改写后默认启用。
        config.disabled = (config.disabled ?? []).filter { $0 != previousID }
        try Self.write(config, to: path(for: scope))
    }

    func remove(id: String, event: HookEvent, scope: HookScope) throws {
        var config = load(scope)
        var list = config.hooks[event.rawValue] ?? []
        list.removeAll { $0.id == id }
        if list.isEmpty {
            config.hooks.removeValue(forKey: event.rawValue)
        } else {
            config.hooks[event.rawValue] = list
        }
        config.disabled = (config.disabled ?? []).filter { $0 != id }
        try Self.write(config, to: path(for: scope))
    }

    /// 写入某作用域的开关状态。
    func setEnabled(_ enabled: Bool, id: String, scope: HookScope) throws {
        var config = load(scope)
        var disabled = Set(config.disabled ?? [])
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        config.disabled = disabled.sorted()
        try Self.write(config, to: path(for: scope))
    }

    /// 把外部配置文件合并进指定作用域；同 ID 覆盖，其余追加。
    func mergeImported(_ incoming: HookConfig, into scope: HookScope) throws {
        var config = load(scope)
        for (event, definitions) in incoming.hooks {
            var list = config.hooks[event] ?? []
            for definition in definitions {
                if let index = list.firstIndex(where: { $0.id == definition.id }) {
                    list[index] = definition
                } else {
                    list.append(definition)
                }
            }
            config.hooks[event] = list
        }
        if !(incoming.disabled ?? []).isEmpty {
            let merged = Set(config.disabled ?? []).union(incoming.disabled ?? [])
            config.disabled = merged.sorted()
        }
        try Self.write(config, to: path(for: scope))
    }

    // MARK: - 日志

    static func loadLogs() -> [HookExecutionRecord] {
        guard let data = FileManager.default.contents(atPath: logPath),
              let records = try? JSONDecoder().decode([HookExecutionRecord].self, from: data) else {
            return []
        }
        return records
    }

    static func writeLogs(_ records: [HookExecutionRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(
            atPath: (logPath as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true
        )
        try? data.write(to: URL(fileURLWithPath: logPath), options: .atomic)
    }
}
