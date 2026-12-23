import Foundation

struct SafetyError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// 安全层：路径沙箱 + 命令放行策略。
///
/// 命令分三档：
///   1. 硬禁止（fork bomb、直写块设备…）：命中即拒绝，不提供一次放行；
///   2. 高敏感（rm / git push / sudo…）：默认需人工确认；
///   3. 低敏感（常见查看、构建、包管理、git 只读…）：默认自动放行。
///
/// 边界由代码强制，而不是靠提示词约束。第三档（自动放行清单）可在设置里增删。
struct SafetyGuard: Sendable {
    /// 硬禁止模式（正则）：命中直接拒绝，连「继续执行一次」都不提供。
    static let hardBlockedPatterns = [
        ":\\(\\)\\s*\\{",              // fork bomb
        ">\\s*/dev/(sd|disk)",         // 直写块设备
        "\\bmkfs(\\.[a-z0-9]+)?\\b",   // 格式化文件系统
    ]

    /// 高敏感命令前缀（默认需确认）。规则库的一份，供设置面板展示与参考。
    static let sensitiveCommandPrefixes = [
        "rm", "sudo", "dd", "shutdown", "reboot", "halt", "diskutil",
        "chmod", "chown", "kill", "killall",
        "curl", "wget", "nc", "ncat", "ssh", "scp",
        "git push", "git reset", "git clean", "git checkout", "git rebase",
    ]

    /// 低敏感命令前缀（默认自动放行）。规则库的一份，供设置面板展示与参考。
    static let defaultAutoRunCommands = [
        // 查看类
        "ls", "cat", "head", "tail", "wc", "pwd", "find", "grep", "rg",
        "diff", "sort", "uniq", "echo", "stat", "tree", "file",
        "sed", "awk", "xargs", "which", "env", "date",
        // 编辑落盘类
        "touch", "mkdir", "cp",
        // Python / Node
        "python", "python3", "pip", "pip3", "pytest", "ipython",
        "node", "npm", "npx", "yarn", "pnpm", "bun", "deno", "tsc",
        "eslint", "prettier", "jest", "vitest",
        // 构建工具链
        "make", "cmake", "ninja", "meson", "cargo", "rustc", "go", "dotnet",
        "java", "javac", "jar", "kotlinc",
        "gradle", "gradlew", "./gradlew", "mvn", "mvnw", "./mvnw",
        "swift", "swiftc", "xcodebuild", "xcrun", "pod", "tuist", "xcodegen",
        "flutter", "dart", "adb",
        "bundle", "rake", "gem", "ruby",
        // git 只读与本地提交
        "git status", "git diff", "git log", "git show", "git branch",
        "git add", "git commit", "git stash", "git fetch", "git remote",
        "git rev-parse", "git tag", "git blame",
    ]

    let root: String
    let allowWrite: Bool
    /// 自动放行总开关：关闭后任何命令都不自动执行，全部需人工确认。
    let autoRunEnabled: Bool
    /// 自动放行的命令前缀（低敏感清单；用户自定义后以用户清单为准）。
    let autoRunCommands: [String]
    /// 硬禁止模式（内置 + 用户追加的危险正则）。
    let hardBlocked: [String]
    let authorizedPaths: [String]

    init(
        rootPath: String,
        allowWrite: Bool,
        autoRunEnabled: Bool = true,
        autoRunCommands: [String] = [],
        extraDangerous: [String] = [],
        authorizedPaths: [String] = []
    ) {
        self.root = SafetyGuard.normalize(rootPath)
        self.allowWrite = allowWrite
        self.autoRunEnabled = autoRunEnabled
        // 关闭总开关时清空清单，任何命令都回到需确认；否则清单为空表示「用内置默认」，
        // 避免用户清空后失去全部放行能力。
        if !autoRunEnabled {
            self.autoRunCommands = []
        } else {
            self.autoRunCommands = autoRunCommands.isEmpty
                ? SafetyGuard.defaultAutoRunCommands
                : autoRunCommands
        }
        self.hardBlocked = SafetyGuard.hardBlockedPatterns + extraDangerous
        self.authorizedPaths = Array(Set(authorizedPaths.map(SafetyGuard.normalize))).sorted()
    }

    /// 设置面板「常用豁免规则」展示用：内置的低敏感与高敏感规则库。
    static var builtinRuleLibrary: (low: [String], high: [String]) {
        (defaultAutoRunCommands, sensitiveCommandPrefixes)
    }

    // MARK: - 路径

    /// 把路径解析成绝对路径，并确保它位于 workspace 或用户临时授权的附件路径内。
    func resolvePath(_ path: String, forWrite: Bool = false) throws -> String {
        let raw = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw SafetyError(message: "路径不能为空") }

        let candidate = SafetyGuard.normalize(raw.hasPrefix("/") ? raw : root + "/" + raw)

        guard isAuthorized(candidate) else {
            let extra = authorizedPaths.isEmpty ? "" : "；附加授权：\(authorizedPaths.joined(separator: "、"))"
            throw SafetyError(message: "路径越界，拒绝访问：\(path)（允许范围：\(root)\(extra)）")
        }

        if forWrite && !allowWrite {
            throw SafetyError(message: "当前是只读模式，写入被拒绝")
        }

        return candidate
    }

    func relativePath(_ absolute: String) -> String {
        if absolute == root { return "." }
        if absolute.hasPrefix(root + "/") {
            return String(absolute.dropFirst(root.count + 1))
        }
        return absolute
    }

    private func isAuthorized(_ candidate: String) -> Bool {
        if candidate == root || candidate.hasPrefix(root + "/") {
            return true
        }

        for item in authorizedPaths {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: item, isDirectory: &isDirectory)
            if exists, isDirectory.boolValue {
                if candidate == item || candidate.hasPrefix(item + "/") {
                    return true
                }
            } else if candidate == item {
                return true
            }
        }
        return false
    }

    /// Python `os.path.abspath` + `normpath` 的等价物：只做词法归一，不解析符号链接。
    static func normalize(_ path: String) -> String {
        let isAbsolute = path.hasPrefix("/")
        var components: [String] = []

        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".":
                continue
            case "..":
                if let last = components.last, last != ".." {
                    components.removeLast()
                } else if !isAbsolute {
                    components.append("..")
                }
            default:
                components.append(String(part))
            }
        }

        let joined = components.joined(separator: "/")
        if isAbsolute { return "/" + joined }
        return joined.isEmpty ? "." : joined
    }

    // MARK: - 命令

    func checkCommand(_ command: String) -> (allowed: Bool, reason: String) {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (false, "空命令") }

        for pattern in hardBlocked {
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                return (false, "命中硬禁止规则 /\(pattern)/（不提供一次放行）")
            }
        }

        // 不经过 shell，因此直接拒绝管道、重定向与命令拼接
        for token in ["|", ";", "&&", "||", ">", "<", "`", "$("] where text.contains(token) {
            return (false, "为安全起见，暂不允许管道、重定向与命令拼接")
        }

        guard let argv = SafetyGuard.shellSplit(text), !argv.isEmpty else {
            return (false, "命令无法解析")
        }

        // 去掉 `VAR=value` 前缀（如 `JAVA_HOME="…" ./gradlew`），再按可执行文件与前缀匹配。
        let effective = SafetyGuard.stripEnvAssignments(argv)
        guard let executable = effective.first else {
            return (false, "命令无法解析")
        }

        let candidates = SafetyGuard.matchCandidates(effective)
        if SafetyGuard.matchesAny(candidates, prefixes: autoRunCommands) {
            return (true, "ok")
        }

        if SafetyGuard.matchesAny(candidates, prefixes: SafetyGuard.sensitiveCommandPrefixes) {
            return (false, "高敏感命令，需确认后执行：\(executable)")
        }

        return (false, "命令不在自动放行清单内：\(executable)（可在设置里加入放行）")
    }

    /// 去掉 argv 开头的 `VAR=value` 环境变量赋值，返回真正的命令部分。
    static func stripEnvAssignments(_ argv: [String]) -> [String] {
        var index = 0
        while index < argv.count, isEnvAssignment(argv[index]) {
            index += 1
        }
        // 全是赋值时退回原样，避免得到空数组。
        return index < argv.count ? Array(argv[index...]) : argv
    }

    private static func isEnvAssignment(_ token: String) -> Bool {
        guard let eq = token.firstIndex(of: "="), eq != token.startIndex else { return false }
        let name = token[token.startIndex..<eq]
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// 生成用于前缀匹配的候选串：原样、去掉开头 `./`、以及只取可执行文件名。
    private static func matchCandidates(_ argv: [String]) -> [String] {
        var candidates = [argv.joined(separator: " ")]
        let first = argv[0]
        if first.hasPrefix("./") {
            var stripped = argv
            stripped[0] = String(first.dropFirst(2))
            candidates.append(stripped.joined(separator: " "))
        }
        if first.contains("/") {
            var basenameOnly = argv
            basenameOnly[0] = (first as NSString).lastPathComponent
            candidates.append(basenameOnly.joined(separator: " "))
        }
        return candidates
    }

    private static func matchesAny(_ candidates: [String], prefixes: [String]) -> Bool {
        for candidate in candidates {
            for prefix in prefixes where candidate == prefix || candidate.hasPrefix(prefix + " ") {
                return true
            }
        }
        return false
    }

    /// 极简的 `shlex.split`：只处理空白、单引号、双引号与反斜杠转义。
    static func shellSplit(_ text: String) -> [String]? {
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var quote: Character?
        var escaped = false

        for char in text {
            if escaped {
                current.append(char)
                hasToken = true
                escaped = false
                continue
            }

            if let active = quote {
                if char == active {
                    quote = nil
                } else if char == "\\" && active == "\"" {
                    escaped = true
                } else {
                    current.append(char)
                }
                hasToken = true
                continue
            }

            switch char {
            case "\\":
                hasToken = true
                escaped = true
            case "\"", "'":
                hasToken = true
                quote = char
            case " ", "\t", "\n":
                if hasToken {
                    tokens.append(current)
                    current = ""
                    hasToken = false
                }
            default:
                current.append(char)
                hasToken = true
            }
        }

        guard quote == nil else { return nil }
        if hasToken { tokens.append(current) }
        return tokens
    }
}
