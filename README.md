# Hawk

Hawk is a native macOS coding agent. It turns a plain-language request into
concrete work — reading files, editing code, running shell commands — inside a
sandboxed workspace, all backed by any OpenAI-compatible model you point it at.
Bring your own local model (Ollama, LM Studio, llama.cpp, vLLM) or a cloud
subscription (OpenAI, DeepSeek, Groq, Moonshot/Kimi, Qwen, Zhipu/GLM, and more).

Built with SwiftUI for macOS.

## Highlights

- **Multi-provider, OpenAI-compatible.** Only needs the standard
  `/chat/completions` and `/models` endpoints, so anything speaking the OpenAI
  API works out of the box.
- **Agentic loop.** The model plans, calls tools, sees the results, and keeps
  going until the task is done — with explicit step limits and loop guards.
- **Sandboxed execution.** Every file read/write and command runs against a
  chosen workspace, behind a command whitelist and a dangerous-pattern filter.
- **Skills.** Drop-in `SKILL.md` folders that inject reusable, task-specific
  instructions when the model decides they apply.
- **Thinking-model aware.** Reasoning models (DeepSeek, Kimi, GLM, Qwen3, ...)
  stream their reasoning and get it echoed back correctly across tool calls.
- **Sessions, context control, and a live log.** Multiple chats, configurable
  history budget, and a full execution trace for auditing.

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
| `edit_file` | In-place, exact-match string replacement |
| `write_file` | Create or overwrite a file |
| `search` | Regex search across files in the workspace |
| `run_cmd` | Run a single shell command (whitelist-restricted) |
| `skill` | Load a registered skill's full instructions by ID |

Hawk also tolerates models that emit tool calls as text (fenced JSON, raw JSON,
or `tool_name(key=value)` syntax) and repairs them into real tool calls.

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

### Skills

A skill is a directory containing a `SKILL.md` file (with optional
`name`/`description` frontmatter) plus any supporting files. Hawk scans, in order:

1. The skills library: `~/Library/Application Support/Hawk/Skills`
2. Project skills: `{workspace}/.hawk/skills`
3. Any custom skill paths you add

Before running a task, Hawk asks the model whether a skill matches the request;
if so, that skill's instructions are loaded into context. Skills are also
loadable on demand through the `skill` tool.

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

Both the allowed-command list and the dangerous-pattern list are user-editable.

### Sessions and context

- Multiple chat sessions in the sidebar (create, rename, delete, switch).
- Sessions persist as JSON under `~/Library/Application Support/Hawk/Sessions/`.
- Context controls: history turn limit, character budget, and auto-trim.
- Optional **memory** loaded at task start: a global memory file and a
  project-level `AGENTS.md` / `.hawk/memory.md`.

### Log center

A dedicated panel shows the full execution trace — model replies, tool calls
(with status, diff, and output), notices, and errors — numbered and color-coded
for debugging and auditing.

## Project layout

| File | Responsibility |
| --- | --- |
| `MyApp.swift` | App entry point and window setup |
| `ContentView.swift` | Root UI: sidebar, main column, composer, model picker, sheets |
| `TranscriptView.swift` | Conversation rendering (Markdown + code highlighting) |
| `AppViewModel.swift` | App state, settings/sessions persistence, provider logic |
| `AgentEngine.swift` | The agent loop and event stream |
| `AgentTools.swift` | Tool schemas and implementations |
| `LLMClient.swift` | OpenAI-compatible streaming client |
| `ToolCallRecovery.swift` | Recovering tool calls emitted as text |
| `SafetyGuard.swift` | Workspace sandbox, whitelist, dangerous-pattern checks |
| `DiffEngine.swift` | Line-level diff for change previews |
| `ContextView.swift` | Context usage and budget configuration |
| `SkillsView.swift` | Skill library browser |
| `LogCenterView.swift` | Execution log panel |
| `SettingsView.swift` | Settings sheet |
| `Models.swift` | Shared models (messages, presets, sessions, errors) |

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
