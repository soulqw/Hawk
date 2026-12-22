import Foundation

/// MCP 配置的读取、保存与解析。
///
/// 只维护一份全局配置：`Application Support/Hawk/mcp.json`。
/// 文件结构见 `MCPConfigFile`，其中 `mcpServers` 段与其他 MCP 客户端通用，便于互相粘贴导入。
struct MCPStore: Sendable {

    // MARK: - 路径

    static var supportRoot: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.path
    }

    static var globalPath: String {
        (supportRoot as NSString).appendingPathComponent("Hawk/mcp.json")
    }

    // MARK: - 读写

    func load() -> MCPConfigFile {
        Self.decode(at: Self.globalPath)
    }

    private static func decode(at path: String) -> MCPConfigFile {
        guard let data = FileManager.default.contents(atPath: path),
              let config = try? JSONDecoder().decode(MCPConfigFile.self, from: data) else {
            return MCPConfigFile()
        }
        return config
    }

    static func write(_ config: MCPConfigFile, to path: String) throws {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(config)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    // MARK: - 查询

    /// 配置里声明的全部 server（按 id 排序，界面展示稳定）。
    func servers() -> [MCPServerConfig] {
        let config = load()
        return config.mcpServers
            .map { key, entry in
                MCPServerConfig(
                    id: key,
                    command: entry.command,
                    args: entry.args ?? [],
                    env: entry.env ?? [:]
                )
            }
            .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    func isEnabled(_ id: String) -> Bool {
        !(load().disabled ?? []).contains(id)
    }

    // MARK: - 编辑

    /// 新增/覆盖若干 server；新加入的默认启用（从 disabled 列表里移除同 id）。
    @discardableResult
    func merge(_ entries: [String: MCPServerEntry]) throws -> [String] {
        var config = load()
        for (id, entry) in entries {
            config.mcpServers[id] = entry
        }
        config.disabled = (config.disabled ?? []).filter { !entries.keys.contains($0) }
        try Self.write(config, to: Self.globalPath)
        return entries.keys.sorted()
    }

    func remove(id: String) throws {
        var config = load()
        config.mcpServers.removeValue(forKey: id)
        config.disabled = (config.disabled ?? []).filter { $0 != id }
        try Self.write(config, to: Self.globalPath)
    }

    func setEnabled(_ enabled: Bool, id: String) throws {
        var config = load()
        var disabled = Set(config.disabled ?? [])
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        config.disabled = disabled.sorted()
        try Self.write(config, to: Self.globalPath)
    }

    /// 整份覆盖配置文本；空白文本表示清空全部 server。
    func replaceAll(withText text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try Self.write(MCPConfigFile(), to: Self.globalPath)
            return
        }
        let entries = try Self.parse(trimmed)
        try Self.write(MCPConfigFile(mcpServers: entries), to: Self.globalPath)
    }

    /// 读取配置文件原文；文件不存在时给一份合法空模板，保证编辑器总有起点。
    func configText() -> String {
        if let data = FileManager.default.contents(atPath: Self.globalPath),
           let text = String(data: data, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(MCPConfigFile()),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    // MARK: - 解析与校验

    /// 宽松解析一份 MCP 配置文本。
    ///
    /// 同时接受两种写法：
    ///   1. 完整形态 `{ "mcpServers": { ... } }`（各客户端导出的标准片段）；
    ///   2. 裸映射 `{ "filesystem": { "command": ... } }`。
    static func parse(_ text: String) throws -> [String: MCPServerEntry] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            throw MCPError.io("无法识别的文本编码")
        }
        // 先整块解成 JSON 对象，判断是否是完整形态。
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let payload: [String: Any]
            if let nested = object["mcpServers"] as? [String: Any] {
                payload = nested
            } else if object["mcpServers"] == nil {
                payload = object
            } else {
                throw MCPError.io("mcpServers 字段格式不正确")
            }
            let stripped = try JSONSerialization.data(withJSONObject: payload)
            let entries = try JSONDecoder().decode([String: MCPServerEntry].self, from: stripped)
            let valid = entries.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty && !$0.value.command.trimmingCharacters(in: .whitespaces).isEmpty }
            guard !valid.isEmpty else {
                throw MCPError.io("没有解析到任何带 command 的 server")
            }
            return valid
        }
        throw MCPError.io("JSON 语法错误")
    }

    /// 校验一段配置文本是否可用，返回错误说明；nil 表示合法。
    static func validate(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "内容为空" }
        do {
            _ = try parse(trimmed)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// 在配置文件原文里定位某个 server 的整段 JSON（从 key 到对应对象结束），
    /// 供「编辑此配置」时在编辑器里选中该项。
    static func range(ofServer id: String, in text: String) -> Range<String.Index>? {
        guard let encoded = try? JSONEncoder().encode(id),
              let needle = String(data: encoded, encoding: .utf8),
              let keyRange = text.range(of: needle) else { return nil }
        // key 之后第一个 '{' 为对象起点，再做花括号配对（跳过字符串里的括号）找到结尾。
        guard let openIndex = text[keyRange.upperBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var index = openIndex
        var inString = false
        var escaped = false
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return keyRange.lowerBound..<text.index(after: index)
                }
            }
            index = text.index(after: index)
        }
        return nil
    }
}
