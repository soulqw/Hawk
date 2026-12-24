# Hawk

**English** | [中文](README.zh-CN.md)

Hawk is a native macOS coding agent. It turns a plain-language request into
concrete work — reading files, editing code, running shell commands — inside a
sandboxed workspace, all backed by any OpenAI-compatible model you point it at.
Bring your own local model (Ollama, LM Studio, llama.cpp, vLLM) or a cloud
subscription (OpenAI, DeepSeek, Groq, Moonshot/Kimi, Qwen, Zhipu/GLM, and more).

Built with SwiftUI for macOS.

## Download

Prebuilt releases are on the [Releases page](https://github.com/soulqw/Hawk/releases/latest). Download `Hawk-1.0.0-macos-arm64.zip`, unzip it, and drag `Hawk.app` into `/Applications`.

The build is ad-hoc signed and not notarized. On first launch, right-click `Hawk.app` → **Open** (or run `xattr -dr com.apple.quarantine Hawk.app`) to bypass Gatekeeper.

## Highlights

- **Multi-provider, OpenAI-compatible.** Only needs the standard
  `/chat/completions` and `/models` endpoints, so anything speaking the OpenAI
  API works out of the box.
- **Agentic loop.** The model plans, calls tools, sees the results, and keeps
  going until the task is done — with explicit step limits and loop guards.
- **Sandboxed execution.** Every file read/write and command runs against a
  chosen workspace, behind a command whitelist and a dangerous-pattern filter.
- **Rules.** Hand-written hard constraints that are always injected first and
  outrank memory and skills — with per-file toggles and in-app editing.
- **Memory.** Long-term conventions and preferences, loaded at task start.
- **Skills.** Drop-in `SKILL.md` folders that inject reusable, task-specific
  instructions when the model decides they apply.
- **Sub-agent orchestration.** A Manager can spawn named sub-agents with their
  own isolated context and delegate work to them.
- **MCP.** Plug in local MCP servers; their tools are exposed to the model and
  called through the same tool loop.
- **Hooks and native notifications.** Lifecycle hooks fire on task completion
  or failure; the built-in hook posts a macOS notification.
- **Managed context.** Layered injection order, rolling-summary compaction, and
  a live view of where the context budget goes.
- **Thinking-model aware.** Reasoning models (DeepSeek, Kimi, GLM, Qwen3, ...)
  stream their reasoning and get it echoed back correctly across tool calls.
- **Sessions and a live log.** Multiple chats plus a full execution trace.

## Features

### Agent loop

Each turn runs a small cycle: send the task, history, and tool schemas to the
model; let it either answer or call tools; execute those tools locally; feed
the results back; then repeat. Loop guards keep it on the rails:

- Configurable max steps per task (default 25).
- Retries on empty responses (up to 3).
- Detects repeated identical tool calls and forces a final answer.
- Detects invented/unknown tools, corrects the model, then falls back to a
  text-only answer.
- A pre-loop routing phase can select a matching **skill** before the main loop.
- Older tool outputs are compacted to placeholders so the context does not grow
  without bound.

### Built-in tools

| Tool | What it does |
| --- | --- |
| `list_dir` | List directory contents inside the workspace |
| `read_file` | Read a file with line numbers (supports offset/limit) |
| `write_file` | Create or overwrite a file |
| `edit_file` | In-place, exact-match string replacement |
| `search` | Regex search across files in the workspace |
| `run_cmd` | Run a single shell command (whitelist-restricted) |
| `skill` | Load a registered skill's full instructions by ID |
| `spawn_agent` | Create a sub-agent (Manager only) |
| `assign_task` | Delegate a task to a sub-agent and wait for it (Manager only) |
| `mcp__<server>__<tool>` | Any tool exposed by a connected MCP server |

Hawk also tolerates models that emit tool calls as text (fenced JSON, raw JSON,
or `tool_name(key=value)` syntax) and repairs them into real tool calls.

### Rules

Rules are the strongest form of context: hard constraints that are injected on
every turn and take precedence over memory and skills unless the user's current
instruction explicitly overrides them.

- **Global rules:** `~/Library/Application Support/Hawk/Rules.md`
- **Project rules:** `{workspace}/.hawk/rules/*.md` — any number of files, so you
  can split by topic (e.g. language style, review checklist)
- Each file can be enabled or disabled individually.
- Each file is capped at 4000 characters when injected.
- An optional `description` in YAML frontmatter is used for the UI only and is
  **never** sent to the model — only the body is injected.

Rules are managed in **Settings → Rules**: browse global and project scopes,
preview a rule read-only and enter an explicit edit mode to change it, create
new project rules, and delete project rules (the global rule cannot be
deleted). Sample files live in [`examples/rules`](examples/rules).

### Memory

Long-term conventions and preferences, loaded at task start (distinct from
rules: memory is softer, and is overridden by the user's current instruction):

- **Global memory:** `~/Library/Application Support/Hawk/Memory.md`
- **Project memory:** `{workspace}/AGENTS.md` or `{workspace}/.hawk/memory.md`

Each memory file is capped at 4000 characters when injected.

### Context assembly and compaction

Everything sent to the model each turn is assembled in a fixed, explicit order
(see `buildBootstrap`):

1. `[规则]` — rules (hard constraints, highest priority)
2. Known sub-agents for this session
3. Authorized paths (uploads / manual grants)
4. `[记忆]` — memory files
5. `[历史摘要]` — the rolling summary of compacted history

Skills are deliberately **not** injected as body text: only their IDs and
summaries are exposed through the `skill` tool schema (capped at 40), and the
full instructions are returned by the tool on demand.

Two mechanisms keep the window under control:

- **Rolling-summary compaction.** Before a task starts, turns that fall outside
  the recent window (default 6 turns) and have not yet been folded are handed to
  the model to merge into `session.historySummary`. Only the summary and a
  counter are updated — the original transcript is untouched, so history stays
  fully auditable.
- **Double-threshold trimming.** History is trimmed first by turn limit
  (`contextTurnLimit`, default 6) and then by character budget
  (`contextCharBudget`, default 16000), never dropping below one turn.

The **Context** panel shows a budget breakdown across six segments — rules,
memory, skill index, history summary, history, system prompt — with character
counts and estimated tokens (`characters / 3`).

### Sub-agent orchestration

The Manager agent can create sub-agents and delegate work:

- `spawn_agent` creates a named sub-agent with its own role brief and an
  isolated context (it cannot see the user conversation).
- `assign_task` sends a self-contained brief to a sub-agent and waits for its
  result summary.

Orchestration tools are exposed to the Manager only and never to sub-agents, so
delegation depth is exactly one. Sub-agents can be created, inspected, and
edited from the UI.

### MCP

Hawk connects to **local MCP servers over stdio**. Configuration is a single
`mcp.json` under `~/Library/Application Support/Hawk/mcp.json` using the common
`mcpServers` shape, so configs can be pasted in from other MCP clients. Tools
from connected servers are namespaced as `mcp__<server>__<tool>` and dispatched
through the same tool loop as built-in tools.

### Hooks and notifications

Lifecycle hooks run command or native actions in response to agent events:

- Events: `TaskCompleted`, `TaskFailed`.
- Scopes: built-in, global user (`~/Library/Application Support/Hawk/hooks.json`),
  and project user (`{workspace}/.hawk/hooks.json`).
- Hooks can run in a sandbox that forbids file writes.

The built-in `TaskCompleted` / `TaskFailed` hooks post a macOS notification.
Notifications can also be toggled manually and their system permission status is
surfaced in **Settings → Notification**.

### Skills

A skill is a directory containing a `SKILL.md` file (with optional
`name`/`description` frontmatter) plus any supporting files. Hawk scans, in order:

1. The skills library: `~/Library/Application Support/Hawk/Skills`
2. Project skills: `{workspace}/.hawk/skills`
3. Any custom skill paths you add

Before running a task, Hawk asks the model whether a skill matches the request;
if so, that skill's instructions are loaded into context. Skills are also
loadable on demand through the `skill` tool.

### Supported providers

All presets are OpenAI-compatible; pick one and Hawk fills in the base URL,
model, and auth for you.

**Local**

| Name | Base URL |
| --- | --- |
| Ollama | `http://localhost:11434/v1` |
| LM Studio | `http://localhost:1234/v1` |
| llama.cpp | `http://localhost:8080/v1` |
| vLLM | `http://localhost:8000/v1` |

**Cloud** (enter your API key once; it is stored per provider)

| Name | Base URL |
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

A **Custom** preset lets you point Hawk at any other OpenAI-compatible endpoint.

Switching to a cloud service that has no key yet opens a connect sheet; cancelling
it rolls the switch back so the app never points at a service it cannot use.

### Safety and permissions

- **Workspace sandbox.** All paths are resolved against the workspace root;
  `..` escapes are rejected.
- **Read-only mode.** Turning off writes rejects every mutating operation.
- **Approval gate.** Optionally require explicit approval before any write or
  command, shown with a diff or command preview.
- **Command whitelist.** Only known-safe command prefixes run by default
  (`ls`, `cat`, `grep`/`rg`, `git status`/`diff`/`log`, `python`, `npm`, ...).
- **Dangerous-pattern filter.** Destructive patterns (`rm -rf`, `sudo`,
  `git push`, `curl`/`wget`, ...) are blocked automatically.
- **No shell chaining.** Pipes, `&&`, redirects, backticks, and `$()` are
  rejected, so a single command is a single command.

Both the allowed-command list and the dangerous-pattern list are user-editable;
auto-run can be turned off entirely so every command requires confirmation.

### Sessions and log center

- Multiple chat sessions in the sidebar (create, rename, delete, switch).
- Sessions persist as JSON under `~/Library/Application Support/Hawk/Sessions/`.
- A dedicated log panel shows the full execution trace — model replies, tool
  calls (with status, diff, and output), notices, and errors — numbered and
  color-coded for debugging and auditing.

### Settings

Settings use a Trae-style layout: a category sidebar on the left, content on the
right. Categories: **Notification**, **Model & Run**, **Rules**, **Skill**,
**Auto-run**, **Hooks**, and **MCP**.

## Project layout

| File | Responsibility |
| --- | --- |
| `MyApp.swift` | App entry point and window setup |
| `ContentView.swift` | Root UI: sidebar, main column, composer, model picker, sheets |
| `TranscriptView.swift` | Conversation rendering (Markdown + code highlighting) |
| `AppViewModel.swift` | App state, settings/sessions persistence, context assembly, provider logic |
| `AgentEngine.swift` | The agent loop and event stream |
| `AgentTools.swift` | Tool schemas and implementations |
| `LLMClient.swift` | OpenAI-compatible streaming client |
| `ToolCallRecovery.swift` | Recovering tool calls emitted as text |
| `SafetyGuard.swift` | Workspace sandbox, whitelist, dangerous-pattern checks |
| `DiffEngine.swift` | Line-level diff for change previews |
| `Models.swift` | Shared models (messages, presets, sessions, tools, errors) |
| `Notifier.swift` | macOS notification delivery |
| `HookModels.swift` / `HookStore.swift` / `HookRunner.swift` | Lifecycle hooks: models, storage, execution |
| `MCPModels.swift` / `MCPStore.swift` / `MCPClient.swift` / `MCPManager.swift` | MCP: models, config storage, stdio client, connection manager |
| `ContextView.swift` | Context usage, budget breakdown, rules block |
| `RulesView.swift` | Rules browser and editor |
| `SkillsView.swift` | Skill library browser |
| `HooksView.swift` | Hook configuration |
| `MCPView.swift` | MCP server management |
| `LogCenterView.swift` | Execution log panel |
| `SettingsView.swift` | Settings sheet |

## Requirements

- macOS 27.0 or later
- Xcode 26.x (project created with Xcode 26.3, Swift 5.0)
- A reachable OpenAI-compatible model endpoint

**Dependencies** (via Swift Package Manager):

- [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) 2.4.1
- [swift-cmark](https://github.com/swiftlang/swift-cmark) 0.4.0
- [NetworkImage](https://github.com/gonzalezreal/NetworkImage) 6.0.0

## Build and run

Open `Hawk.xcodeproj` in Xcode and run the **Hawk** scheme, or build from the
command line:

```bash
xcodebuild -project Hawk.xcodeproj -scheme Hawk \
  -configuration Debug -destination 'platform=macOS' build
```

If the Swift macro plugin fails with a malformed-response error in a restricted
environment, disable the build sandbox:

```bash
xcodebuild -project Hawk.xcodeproj -scheme Hawk \
  -configuration Debug -destination 'platform=macOS' \
  OTHER_SWIFT_FLAGS="-disable-sandbox" build
```

Then:

1. Point Hawk at a model — pick a provider and (for cloud services) enter your
   API key.
2. Choose a workspace folder.
3. Type your task and hit send.

## Configuration and storage

| What | Where |
| --- | --- |
| Settings | `UserDefaults`, key `MyApp.settings.v1` |
| Recent models | `UserDefaults`, key `MyApp.recentModels.v1` |
| Current session id | `UserDefaults`, key `MyApp.currentSessionID` |
| Sessions | `~/Library/Application Support/Hawk/Sessions/{uuid}.json` |
| Skills library | `~/Library/Application Support/Hawk/Skills` |
| Global memory | `~/Library/Application Support/Hawk/Memory.md` |
| Project memory | `{workspace}/AGENTS.md` or `{workspace}/.hawk/memory.md` |
| Global rules | `~/Library/Application Support/Hawk/Rules.md` |
| Project rules | `{workspace}/.hawk/rules/*.md` |
| MCP servers | `~/Library/Application Support/Hawk/mcp.json` |
| Hooks (global) | `~/Library/Application Support/Hawk/hooks.json` |
| Hooks (project) | `{workspace}/.hawk/hooks.json` |
