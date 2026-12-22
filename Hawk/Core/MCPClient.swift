import Foundation

/// 解析 GUI 应用拿不到的登录 shell PATH。
///
/// `.app` 从 launchd 启动时环境极简，往往找不到 `npx` / `node` / `uvx`。
/// 这里问一次用户的登录 shell 要真实 PATH 并缓存，尽量让「命令名」也能起来。
enum MCPProcessEnvironment {
    static let loginPATH: String = {
        let fallback = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-ilc", "command printf '%s' \"$PATH\""]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return fallback
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var text = String(data: data, encoding: .utf8) ?? ""
        // 交互式 shell 可能夹带额外输出，取含 /usr/bin 的最后一行。
        if let line = text.split(separator: "\n").last(where: { $0.contains("/usr/bin") }) {
            text = String(line)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("/") else { return fallback }
        return text.contains(fallback) ? text : text + ":" + fallback
    }()
}

/// 单个本地 MCP server 的 stdio 客户端。
///
/// 协议就是「按行分隔的 JSON-RPC 2.0」：写一行请求到子进程 stdin，按 `id` 匹配读回一行响应。
/// 只实现脚手架所需的三件事：`initialize` 握手、`tools/list` 发现、`tools/call` 调用。
actor MCPClient {

    private let config: MCPServerConfig
    private let protocolVersion = "2024-11-05"
    private let requestTimeout: TimeInterval = 30

    /// 承载子进程引用的盒子：让「App 退出时同步 kill」这种非隔离调用也能拿到进程。
    private final class ProcessBox: @unchecked Sendable {
        var process: Process?
    }
    private let box = ProcessBox()

    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var buffer = Data()
    private var stderrBuffer = Data()
    private var didStop = false

    init(config: MCPServerConfig) {
        self.config = config
    }

    /// App 退出时的同步兜底：直接终止子进程。
    nonisolated func terminateNow() {
        box.process?.terminate()
    }

    // MARK: - 启动与握手

    func start() async throws -> MCPHandshake {
        guard box.process == nil else { throw MCPError.alreadyRunning }
        didStop = false

        let process = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.environment = Self.makeEnvironment(extra: config.env)
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())

        if config.command.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: config.command)
            process.arguments = config.args
        } else {
            // 用 env 兜底，让 PATH 中的命令名也能解析到。
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [config.command] + config.args
        }

        do {
            try process.run()
        } catch {
            throw MCPError.launchFailed(error.localizedDescription)
        }

        box.process = process
        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        stderrHandle = errPipe.fileHandleForReading

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            Task { await self.ingest(data) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            Task { await self.captureStderr(data) }
        }
        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            Task { await self.handleTermination(status: proc.terminationStatus) }
        }

        let result = try await request("initialize", params: [
            "protocolVersion": protocolVersion,
            "capabilities": [String: Any](),
            "clientInfo": ["name": "Hawk", "version": "1.0"]
        ])
        try notify("notifications/initialized", params: [String: Any]())

        let serverInfo = result["serverInfo"] as? [String: Any]
        return MCPHandshake(
            serverName: serverInfo?["name"] as? String,
            serverVersion: serverInfo?["version"] as? String,
            protocolVersion: result["protocolVersion"] as? String
        )
    }

    // MARK: - 工具

    func listTools() async throws -> [MCPToolDescriptor] {
        let result = try await request("tools/list", params: [String: Any]())
        let tools = result["tools"] as? [[String: Any]] ?? []
        return tools.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return MCPToolDescriptor(
                name: name,
                description: item["description"] as? String,
                inputSchema: item["inputSchema"].map(JSONValue.from)
            )
        }
    }

    func callTool(name: String, arguments: [String: Any]) async throws -> String {
        let result = try await request("tools/call", params: ["name": name, "arguments": arguments])
        let content = result["content"] as? [[String: Any]] ?? []
        let texts = content.compactMap { $0["text"] as? String }
        if !texts.isEmpty { return texts.joined(separator: "\n") }
        return Self.prettyString(result)
    }

    // MARK: - 停止

    func stop() async {
        didStop = true
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        for (_, continuation) in pending {
            continuation.resume(throwing: MCPError.stopped)
        }
        pending.removeAll()
        if let process = box.process, process.isRunning {
            process.terminate()
        }
        try? stdinHandle?.close()
        box.process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
    }

    // MARK: - 发送

    private func request(_ method: String, params: [String: Any]) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: message)
        let timeout = requestTimeout

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            guard !didStop, let stdinHandle else {
                continuation.resume(throwing: MCPError.notRunning)
                return
            }
            pending[id] = continuation
            do {
                try stdinHandle.write(contentsOf: data)
                try stdinHandle.write(contentsOf: Data([0x0A]))
            } catch {
                pending[id] = nil
                continuation.resume(throwing: MCPError.io(error.localizedDescription))
                return
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                await self?.timeout(id)
            }
        }
    }

    private func notify(_ method: String, params: [String: Any]) throws {
        guard let stdinHandle else { throw MCPError.notRunning }
        let message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: message)
        try stdinHandle.write(contentsOf: data)
        try stdinHandle.write(contentsOf: Data([0x0A]))
    }

    // MARK: - 接收

    private func ingest(_ data: Data) {
        buffer.append(data)
        let newline = Data([0x0A])
        while let range = buffer.range(of: newline) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            guard !lineData.isEmpty else { continue }
            handleLine(lineData)
        }
    }

    private func handleLine(_ lineData: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let id = object["id"] as? Int,
              let continuation = pending.removeValue(forKey: id) else {
            // 没有 id（通知）或不是我们的响应（如服务器发起的请求），脚手架阶段忽略。
            return
        }
        if let error = object["error"] as? [String: Any] {
            continuation.resume(throwing: MCPError.rpc(error["message"] as? String ?? "未知错误"))
            return
        }
        let result = object["result"] as? [String: Any] ?? [:]
        continuation.resume(returning: result)
    }

    private func captureStderr(_ data: Data) {
        stderrBuffer.append(data)
        if stderrBuffer.count > 8000 {
            stderrBuffer.removeFirst(stderrBuffer.count - 8000)
        }
    }

    private func timeout(_ id: Int) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(throwing: MCPError.timeout)
    }

    private func handleTermination(status: Int32) {
        guard !didStop else { return }
        let tail = String(data: stderrBuffer, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detail = tail.isEmpty ? "退出码 \(status)" : tail
        for (_, continuation) in pending {
            continuation.resume(throwing: MCPError.terminated(detail))
        }
        pending.removeAll()
        box.process = nil
    }

    // MARK: - 辅助

    private static func makeEnvironment(extra: [String: String]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = MCPProcessEnvironment.loginPATH
        for (key, value) in extra {
            environment[key] = value
        }
        return environment
    }

    private static func prettyString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
