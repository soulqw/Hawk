# Hawk

[English](README.md) | **中文**

Hawk 是一个原生 macOS 编码代理。它把一句自然语言需求变成真正落地的改动——读文件、改代码、执行 shell 命令——全部发生在受沙箱约束的工作区内，底层可由任意 OpenAI 兼容模型驱动。既可以用本地模型（Ollama、LM Studio、llama.cpp、vLLM），也可以接云端服务（OpenAI、DeepSeek、Groq、Moonshot/Kimi、Qwen、Zhipu/GLM 等）。

基于 SwiftUI 构建，只面向 macOS。

## 下载安装

预编译版本见 [Releases 页面](https://github.com/soulqw/Hawk/releases/latest)。下载 `Hawk-1.0.0-macos-arm64.zip`，解压后将 `Hawk.app` 拖入「应用程序」。

该构建为 ad-hoc 签名、未做公证。首次打开请右键 `Hawk.app` →「打开」（或执行 `xattr -dr com.apple.quarantine Hawk.app`）以绕过 Gatekeeper。

## 亮点

- **多服务、OpenAI 兼容。** 只需要标准的 `/chat/completions` 与 `/models` 两个接口，凡支持 OpenAI API 的服务开箱即用。
- **Agent 循环。** 模型先规划、再调用工具、看到结果后继续，直到任务完成——配有明确的步数上限与循环守卫。
- **沙箱执行。** 每次读写文件、执行命令都限定在选定的工作区内，并受命令白名单与危险模式过滤保护。
- **规则（Rules）。** 手写的硬性约束，每轮最先注入，优先级高于记忆与技能；支持逐条启停与在应用内编辑。
- **记忆（Memory）。** 长期的约定与偏好，任务开始时装载。
- **技能（Skills）。** 即插即用的 `SKILL.md` 目录，在模型判断适用时注入可复用的领域指令。
- **子 Agent 编排。** Manager 可以创建拥有独立上下文的具名子 Agent，并把任务派发给它们。
- **MCP。** 接入本地 MCP server，其工具直接暴露给模型，走同一套工具循环。
- **生命周期 Hook 与系统通知。** 任务完成或失败时触发 Hook；内置 Hook 会发出 macOS 系统通知。
- **受控的上下文。** 固定的分层注入顺序、滚动摘要压缩，以及一块实时的上下文预算视图。
- **推理模型友好。** 对推理模型（DeepSeek、Kimi、GLM、Qwen3 等）的思维链流式输出做正确处理，并在工具调用间正确回传。
- **多会话与实时日志。** 多个聊天会话，外加一份完整的执行轨迹。

## 功能

### Agent 循环

每一轮跑一个小的循环：把任务、历史与工具 schema 发给模型；让它回答或调用工具；在本地执行这些工具；把结果喂回去；如此往复。循环守卫保证它不跑偏：

- 每个任务可配置最大步数（默认 25）。
- 空响应自动重试（最多 3 次）。
- 检测到重复的相同工具调用后，强制模型给出最终答复。
- 检测到编造/未知工具时先纠正模型，再退化为纯文本答复。
- 主循环前有一个路由阶段，可以预先选中匹配的**技能**。
- 较早的工具输出会被压缩成占位符，避免上下文无限增长。

### 内置工具

| 工具 | 作用 |
| --- | --- |
| `list_dir` | 列出工作区内的目录内容 |
| `read_file` | 带行号读取文件（支持 offset/limit） |
| `write_file` | 创建或覆盖文件 |
| `edit_file` | 原地、精确匹配的字符串替换 |
| `search` | 在工作区内按正则搜索文件内容 |
| `run_cmd` | 执行单条 shell 命令（受白名单限制） |
| `skill` | 按 ID 加载某个已注册技能的完整指令 |
| `spawn_agent` | 创建一个子 Agent（仅 Manager） |
| `assign_task` | 把任务派发给子 Agent 并等待其汇总（仅 Manager） |
| `mcp__<server>__<tool>` | 任意由已连接 MCP server 暴露的工具 |

Hawk 同样容忍那些把工具调用写成文本输出的模型（围栏 JSON、裸 JSON 或 `tool_name(key=value)` 语法），并把它们修复成真正的工具调用。

### 规则（Rules）

规则是最强的上下文形式：它是每轮都会注入的硬性约束，优先级高于记忆与技能，除非用户当前指令明确推翻。

- **全局规则：** `~/Library/Application Support/Hawk/Rules.md`
- **项目规则：** `{workspace}/.hawk/rules/*.md`——可以放任意多份文件，便于按主题拆分（例如语言规范、评审要点）
- 每个文件都可单独启用/停用。
- 注入时每个文件上限 4000 字符。
- YAML frontmatter 里可选的 `description` 只用于界面展示，**永远不会**发给模型——只有正文会被注入。

规则在**设置 → 规则**中管理：浏览全局与项目两个作用域，默认只读预览、需要显式进入编辑模式才能修改，可新建项目规则，可删除项目规则（全局规则不可删除）。示例文件见 [`examples/rules`](examples/rules)。

### 记忆（Memory）

长期的约定与偏好，任务开始时装载（与规则的区别：记忆更"软"，会被用户当前指令覆盖）：

- **全局记忆：** `~/Library/Application Support/Hawk/Memory.md`
- **项目记忆：** `{workspace}/AGENTS.md` 或 `{workspace}/.hawk/memory.md`

注入时每个记忆文件上限 4000 字符。

### 上下文装配与压缩

每轮发给模型的内容都按固定且明确的顺序装配（见 `buildBootstrap`）：

1. `[规则]`——规则（硬性约束，优先级最高）
2. 本会话已知的子 Agent 清单
3. 已授权路径（上传附件 / 手动授权）
4. `[记忆]`——记忆文件
5. `[历史摘要]`——被压缩折叠后的滚动摘要

技能刻意**不**作为正文注入：只通过 `skill` 工具 schema 暴露其 ID 与摘要（上限 40 个），完整指令由工具按需回传。

两套机制把上下文窗口控制住：

- **滚动摘要压缩。** 任务开始前，落在最近窗口之外（默认 6 轮）且尚未折叠的轮次会交给模型，合并进 `session.historySummary`。只更新摘要与计数器——原始 transcript 保持不动，因此历史始终可完整回溯与审计。
- **双阈值裁剪。** 先按轮数上限（`contextTurnLimit`，默认 6）裁剪，再按字符预算（`contextCharBudget`，默认 16000）裁剪，且至少保留一轮。

**上下文**面板会展示六个分段的预算占用——规则、记忆、技能索引、历史摘要、历史对话、系统提示——给出字符数与估算 token（`字符数 / 3`）。

### 子 Agent 编排

Manager Agent 可以创建子 Agent 并派发任务：

- `spawn_agent` 创建一个具名子 Agent，带独立的职责简报与隔离的上下文（它看不到你与用户的对话）。
- `assign_task` 把一份自包含的任务简报发给子 Agent，并等待它的结果摘要。

编排工具只暴露给 Manager、永不暴露给子 Agent，因此委派深度恒为 1。子 Agent 可在界面上创建、查看与编辑。

### MCP

Hawk 通过 **stdio 接入本地 MCP server**。配置是单份 `~/Library/Application Support/Hawk/mcp.json`，采用通用的 `mcpServers` 结构，因此可以直接从其它 MCP 客户端粘贴导入。已连接 server 的工具以 `mcp__<server>__<tool>` 命名，与内置工具走同一条工具循环。

### Hook 与通知

生命周期 Hook 会响应 Agent 事件执行命令或原生动作：

- 事件：`TaskCompleted`、`TaskFailed`。
- 作用域：内置、全局用户（`~/Library/Application Support/Hawk/hooks.json`）、项目用户（`{workspace}/.hawk/hooks.json`）。
- Hook 可以在禁止文件写入的沙箱中执行。

内置的 `TaskCompleted` / `TaskFailed` Hook 会发出 macOS 系统通知。通知也可手动总开关，并在**设置 → 通知**里展示系统授权状态。

### 技能（Skills）

一个技能就是一个包含 `SKILL.md`（可带 `name`/`description` frontmatter）的目录，外加若干附属文件。Hawk 按以下顺序扫描：

1. 技能库：`~/Library/Application Support/Hawk/Skills`
2. 项目技能：`{workspace}/.hawk/skills`
3. 你添加的自定义技能路径

任务开始前，Hawk 会先问模型这次请求是否匹配某个技能；匹配则把该技能的指令载入上下文。技能也可以通过 `skill` 工具按需加载。

### 支持的服务

所有预设都是 OpenAI 兼容的；选一个，Hawk 会为你填好 base URL、模型与鉴权。

**本地**

| 名称 | Base URL |
| --- | --- |
| Ollama | `http://localhost:11434/v1` |
| LM Studio | `http://localhost:1234/v1` |
| llama.cpp | `http://localhost:8080/v1` |
| vLLM | `http://localhost:8000/v1` |

**云端**（API Key 只需填一次，按服务单独保存）

| 名称 | Base URL |
| --- | --- |
| OpenAI | `https://api.openai.com/v1` |
| DeepSeek | `https://api.deepseek.com/v1` |
| Groq | `https://api.groq.com/openai/v1` |
| OpenRouter | `https://openrouter.ai/api/v1` |
| Moonshot / Kimi | `https://api.moonshot.cn/v1` |
| Qwen / 通义千问 | `https://dashscope.aliyuncs.com/compatible-mode/v1` |
| Zhipu / GLM | `https://open.bigmodel.cn/api/paas/v4` |
| SiliconFlow | `https://api.siliconflow.cn/v1` |
| Together AI | `https://api.together.xyz/v1` |

另有 **Custom** 预设，可指向任意其它 OpenAI 兼容端点。

切换到尚未配置 Key 的云服务会弹出连接窗口；取消则回滚这次切换，保证应用不会指向一个用不了的服务。

### 安全与权限

- **工作区沙箱。** 所有路径都相对工作区根目录解析；拒绝 `..` 越界。
- **只读模式。** 关闭写入后，所有会改动磁盘的操作一律拒绝。
- **审批闸门。** 可选地在任何写入或命令前要求显式确认，并附 diff 或命令预览。
- **命令白名单。** 默认只放行已知安全的前缀（`ls`、`cat`、`grep`/`rg`、`git status`/`diff`/`log`、`python`、`npm` 等）。
- **危险模式过滤。** 破坏性模式（`rm -rf`、`sudo`、`git push`、`curl`/`wget` 等）自动拦截。
- **禁止 shell 串联。** 管道、`&&`、重定向、反引号与 `$()` 一律拒绝，一条命令就是一条命令。

白名单与危险模式清单都可以由用户编辑；自动放行也可以整体关闭，让每条命令都需要确认。

### 会话与日志中心

- 侧栏支持多会话（新建、重命名、删除、切换）。
- 会话以 JSON 持久化在 `~/Library/Application Support/Hawk/Sessions/`。
- 专门的日志面板展示完整执行轨迹——模型回复、工具调用（含状态、diff、输出）、提示与错误——带序号与配色，便于调试与审计。

### 设置

设置采用 Trae 式的布局：左侧分类栏、右侧内容。分类包括：**通知**、**模型与运行**、**规则**、**Skill**、**自动放行**、**Hooks**、**MCP**。

## 工程结构

| 文件 | 职责 |
| --- | --- |
| `MyApp.swift` | 应用入口与窗口设置 |
| `ContentView.swift` | 根界面：侧栏、主列、输入框、模型选择器、各类弹窗 |
| `TranscriptView.swift` | 对话渲染（Markdown + 代码高亮） |
| `AppViewModel.swift` | 应用状态、设置/会话持久化、上下文装配、服务逻辑 |
| `AgentEngine.swift` | Agent 循环与事件流 |
| `AgentTools.swift` | 工具 schema 与实现 |
| `LLMClient.swift` | OpenAI 兼容的流式客户端 |
| `ToolCallRecovery.swift` | 把以文本形式输出的工具调用修复回来 |
| `SafetyGuard.swift` | 工作区沙箱、白名单、危险模式检查 |
| `DiffEngine.swift` | 变更预览用的行级 diff |
| `Models.swift` | 共享模型（消息、预设、会话、工具、错误） |
| `Notifier.swift` | macOS 通知投递 |
| `HookModels.swift` / `HookStore.swift` / `HookRunner.swift` | 生命周期 Hook：模型、存储、执行 |
| `MCPModels.swift` / `MCPStore.swift` / `MCPClient.swift` / `MCPManager.swift` | MCP：模型、配置存储、stdio 客户端、连接管理 |
| `ContextView.swift` | 上下文占用、预算分配、规则区块 |
| `RulesView.swift` | 规则浏览与编辑 |
| `SkillsView.swift` | 技能库浏览 |
| `HooksView.swift` | Hook 配置 |
| `MCPView.swift` | MCP server 管理 |
| `LogCenterView.swift` | 执行日志面板 |
| `SettingsView.swift` | 设置面板 |

## 环境要求

- macOS 27.0 或更高
- Xcode 26.x（工程用 Xcode 26.3 创建，Swift 5.0）
- 一个可访问的 OpenAI 兼容模型端点

**依赖**（通过 Swift Package Manager）：

- [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) 2.4.1
- [swift-cmark](https://github.com/swiftlang/swift-cmark) 0.4.0
- [NetworkImage](https://github.com/gonzalezreal/NetworkImage) 6.0.0

## 构建与运行

用 Xcode 打开 `Hawk.xcodeproj` 并运行 **Hawk** scheme，或从命令行构建：

```bash
xcodebuild -project Hawk.xcodeproj -scheme Hawk \
  -configuration Debug -destination 'platform=macOS' build
```

如果在受限环境中遇到 Swift 宏插件报 malformed response，可关闭构建沙箱：

```bash
xcodebuild -project Hawk.xcodeproj -scheme Hawk \
  -configuration Debug -destination 'platform=macOS' \
  OTHER_SWIFT_FLAGS="-disable-sandbox" build
```

然后：

1. 配置模型——选择一个服务，云端服务填入 API Key。
2. 选择一个工作区目录。
3. 输入任务并回车。

## 配置与存储位置

| 内容 | 位置 |
| --- | --- |
| 设置 | `UserDefaults`，键 `MyApp.settings.v1` |
| 最近使用模型 | `UserDefaults`，键 `MyApp.recentModels.v1` |
| 当前会话 id | `UserDefaults`，键 `MyApp.currentSessionID` |
| 会话 | `~/Library/Application Support/Hawk/Sessions/{uuid}.json` |
| 技能库 | `~/Library/Application Support/Hawk/Skills` |
| 全局记忆 | `~/Library/Application Support/Hawk/Memory.md` |
| 项目记忆 | `{workspace}/AGENTS.md` 或 `{workspace}/.hawk/memory.md` |
| 全局规则 | `~/Library/Application Support/Hawk/Rules.md` |
| 项目规则 | `{workspace}/.hawk/rules/*.md` |
| MCP server | `~/Library/Application Support/Hawk/mcp.json` |
| Hook（全局） | `~/Library/Application Support/Hawk/hooks.json` |
| Hook（项目） | `{workspace}/.hawk/hooks.json` |
