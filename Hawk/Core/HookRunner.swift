import Foundation

/// Hook 执行引擎：把合并后的 Hook 落到真实子进程。
///
/// 约定与 Trae / Claude Code 一致：命令交给 `/bin/sh -c`，事件负载从 stdin 以 JSON 传入，
/// 同时拆成 `HAWK_*` 环境变量方便 shell 脚本直接引用。执行全程不阻塞界面。
enum HookRunner {
    /// 顺序执行，保证日志顺序与配置顺序一致。
    static func run(_ hooks: [ResolvedHook], payload: HookPayload, sandboxed: Bool) async -> [HookExecutionRecord] {
        guard !hooks.isEmpty else { return [] }
        return await Task.detached(priority: .utility) {
            hooks.map { execute($0, payload: payload, sandboxed: sandboxed) }
        }.value
    }

    /// `Run in Sandbox`：允许一切读取与系统服务，但禁止写文件（临时目录除外）。
    /// 这样 Hook 依然能弹通知、读项目，却动不了用户的文件。
    private static let sandboxProfile = """
    (version 1)
    (allow default)
    (deny file-write*)
    (allow file-write* (subpath "/private/var/folders") (subpath "/private/tmp") (subpath "/tmp"))
    """

    private static let maxOutputChars = 4000

    private static func execute(_ hook: ResolvedHook, payload: HookPayload, sandboxed: Bool) -> HookExecutionRecord {
        // 原生 Hook：由 Hawk 应用自身执行，不落子进程。
        if hook.definition.native == "notify" {
            return executeNativeNotify(hook, payload: payload)
        }
        return executeShell(hook, payload: payload, sandboxed: sandboxed)
    }

    /// 内置「系统通知」：交给应用自身的通知中心，带应用图标与默认提示音。
    private static func executeNativeNotify(_ hook: ResolvedHook, payload: HookPayload) -> HookExecutionRecord {
        let started = Date()
        let body = payload.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = Notifier.shared.post(
            subtitle: HookEvent(rawValue: payload.event)?.title,
            body: body.isEmpty ? "（无摘要）" : body
        )
        return HookExecutionRecord(
            hookID: hook.id,
            event: hook.event.rawValue,
            origin: hook.origin.title,
            command: hook.definition.command,
            startedAt: started,
            duration: Date().timeIntervalSince(started),
            exitCode: 0,
            output: status,
            timedOut: false,
            sandboxed: false
        )
    }

    private static func executeShell(_ hook: ResolvedHook, payload: HookPayload, sandboxed: Bool) -> HookExecutionRecord {
        let started = Date()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payloadData = (try? encoder.encode(payload)) ?? Data()

        let process = Process()
        if sandboxed {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", sandboxProfile, "/bin/sh", "-c", hook.definition.command]
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", hook.definition.command]
        }

        let workingDirectory = payload.workspace.trimmingCharacters(in: .whitespacesAndNewlines)
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory.isEmpty ? NSHomeDirectory() : workingDirectory)

        var environment = ProcessInfo.processInfo.environment
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (environment["PATH"].map { $0 + ":" } ?? "") + extraPath
        environment["HAWK_EVENT"] = payload.event
        environment["HAWK_SESSION_ID"] = payload.sessionID
        environment["HAWK_WORKSPACE"] = payload.workspace
        environment["HAWK_MODEL"] = payload.model
        environment["HAWK_SUMMARY"] = payload.summary
        environment["HAWK_ERROR"] = payload.error ?? ""
        environment["HAWK_HOOK_ID"] = hook.id
        process.environment = environment

        let stdinPipe = Pipe()
        let outputPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        let lock = NSLock()
        var outputData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = (try? outputPipe.fileHandleForReading.readToEnd()) ?? nil
            lock.lock()
            outputData = data ?? Data()
            lock.unlock()
            group.leave()
        }

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }

        var launchFailed = false
        do {
            try process.run()
            // 负载写完立刻关掉 stdin，避免 Hook 侧等待输入而卡住。
            stdinPipe.fileHandleForWriting.write(payloadData)
            try? stdinPipe.fileHandleForWriting.close()
        } catch {
            launchFailed = true
            // 进程没起来时，管道写端还握在父进程手里，readToEnd 会等不到 EOF 而挂住。
            try? stdinPipe.fileHandleForWriting.close()
            try? outputPipe.fileHandleForWriting.close()
        }

        var timedOut = false
        if !launchFailed {
            if semaphore.wait(timeout: .now() + hook.definition.resolvedTimeout) == .timedOut {
                timedOut = true
                process.terminate()
                if semaphore.wait(timeout: .now() + 3) == .timedOut {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }

        group.wait()

        lock.lock()
        let merged = outputData
        lock.unlock()

        var output = String(data: merged, encoding: .utf8) ?? ""
        if launchFailed {
            output = output.isEmpty ? "启动失败：找不到可执行文件" : output
        }
        if timedOut {
            output += "\n[已超时，进程被终止]"
        }
        output = truncate(output.trimmingCharacters(in: .whitespacesAndNewlines))

        return HookExecutionRecord(
            hookID: hook.id,
            event: hook.event.rawValue,
            origin: hook.origin.title,
            command: hook.definition.command,
            startedAt: started,
            duration: Date().timeIntervalSince(started),
            exitCode: launchFailed ? nil : process.terminationStatus,
            output: output,
            timedOut: timedOut,
            sandboxed: sandboxed
        )
    }

    private static func truncate(_ text: String) -> String {
        guard text.count > maxOutputChars else { return text }
        return String(text.prefix(maxOutputChars)) + "\n… [输出过长，已截断]"
    }
}
