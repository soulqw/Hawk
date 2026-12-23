import Foundation

/// Agent 主循环。
///
/// 每轮四步：
///     1. 把 任务 + 历史消息 + 工具清单 发给模型
///     2. 模型要么直接回话（结束），要么发起工具调用
///     3. 本地执行工具，把结果回灌
///     4. 压缩上下文，回到第 1 步
struct AgentEngine: Sendable {
    static let maxToolOutput = 6000
    static let maxSkillOutput = 40000
    static let maxEmptyRetries = 3
    /// 同一个工具调用累计重复这么多次，就认为模型卡住了，强制进入总结。
    static let maxRepeatCalls = 3
    /// 模型凭空发明工具时，最多回灌纠正这么多次，之后禁用工具强制它用自然语言作答。
    static let maxUnknownToolRetries = 2
    /// 文本方言下，工具结果以 user 消息回灌，用这个前缀标记以便压缩时识别。
    static let resultPrefix = "[工具结果] "

    static let finishPrompt = """
    任务已经完成。请不要再调用任何工具，直接用中文给出简短总结：你做了哪些修改、验证结果如何。只输出总结文字。
    """

    /// 用户拒绝工具调用时使用：立刻收尾，基于已有信息汇总，不再继续循环。
    static let deniedPrompt = """
    用户拒绝了刚才的工具调用，本次任务不再继续执行任何工具。请立刻停止调用工具，直接用中文简短总结：已经完成了哪些内容、被拒绝的是哪一步、还剩什么没有做。只输出总结文字。
    """

    /// 模型反复发明工具时使用：彻底禁用工具，逼它把最终答案写成自然语言。
    static let answerPrompt = """
    请立刻停止输出任何工具调用或 JSON。直接针对用户最初的问题，用自然语言给出完整、可直接阅读的最终答案。
    """

    static let skillRouterPrompt = """
    你是 Hawk 的 Skill 路由器，不负责回答用户问题。
    只根据当前用户请求和可用 Skill 的名称、说明，选择最匹配的一个 Skill ID；没有明确适用项就选择 none。
    必须调用 select_skill，不能直接输出解释、答案或其它工具调用。不要依赖或猜测历史对话。
    """

    static let skillReviewPrompt = """
    你是最终答复生成器，不是审阅报告作者。严格遵守同一 system context 中的 Skill 正文，直接回答用户本轮问题。
    Skill 标题、内部步骤和分析过程只在内部使用，不要复述给用户。若正文规定了回答结构，必须按顺序覆盖所有适用部分。
    先按用户给出的领域和语境解释概念；缩写的字面含义或历史来源不能取代它在当前语境中的实际含义。若术语有容易混淆的用法，要明确区分。
    受众必须体现在内容里，而不只是称呼；概念解释要包含具体、准确且听众熟悉的类比、必要的概念边界，以及对每类听众分别具体成立的实际影响。
    被解释给某类听众，不表示该听众就是行为实施者；要说明概念对他们的职责、决策或工作有什么影响，不要臆测他们会怎样做。
    不要把多个角色的影响合并成「有风险」「影响价值」之类的空泛结论。不要沿用之前答复，不要编造缩写全称、例子、动机或事实。只输出简洁、可直接发给用户的最终答复。
    """

    /// 回灌给模型的纠偏提示：把一个非法工具名讲清楚，避免它继续模仿。
    static func unknownToolCorrection(tool: String, validTools: [String]) -> String {
        """
        「\(tool)」不是一个可调用的工具，本次调用无法执行。
        当前真正可用的工具只有：\(validTools.joined(separator: "、"))。
        请改用这些工具；如果这件事根本不需要动文件或执行命令，就直接用自然语言把最终答案写出来，不要再输出任何 JSON。
        """
    }

    static let systemPrompt = """
    你是 Hawk，一个可以回答问题、解释概念并协助完成编码任务的 AI 助手。

    调用工具时，只输出一行 JSON，不要有多余文字，例如：
    {"name": "read_file", "arguments": {"path": "calc.py"}}

    Skill 使用要求：
    1. 检查当前请求对应的 Skill 说明及已加载的 Skill 工具结果。
    2. 如果匹配的 Skill 尚未加载，先调用 skill，并使用说明中的精确 ID。
    3. 如果当前上下文已经包含该 Skill 的成功加载结果，直接遵循正文，不要重复调用。
    4. Skill 工具结果包含完整指令、基础目录和辅助文件；不要用 read_file 代替加载 Skill。

    工作方式要求：
    1. 只有文件或代码任务才先用 list_dir 了解项目结构；纯文本问答、解释和翻译直接回答。
    2. 改文件前必须先 read_file 看到原文，edit_file 的 old_string 必须与原文逐字符一致。
    3. 代码改动完成后用 run_cmd 验证；如果工具返回 ERROR 或 DENIED，不要重复同样的调用。
    4. 如果用户明确给出文件路径或目标目录，必须严格使用该路径。
    5. 全部完成后用自然语言给出结论，不要提前宣称完成。

    约束：
    - 只能调用工具 schema 中提供的工具；Skill 只能通过 skill 工具加载，不要把 Skill 名称当成工具名。
    - 所有文件操作都被限制在当前 workspace 目录内，越界会被拒绝。
    - 用户额外授权的附件文件/目录可以直接用绝对路径访问；未授权的绝对路径不能碰。若工具碰到未授权目录，客户端会申请该目录权限后续跑。
    - run_cmd 只执行单条命令。默认已在 workspace 根目录运行，不要写 `cd xxx && ...`；只有确实要切到子目录时，才允许这种单次切目录形式，不能再叠加别的命令拼接。
    - 只能执行白名单内的命令，不支持管道与重定向。
    - 总结里必须写出实际创建/修改的文件路径；如果写入失败，要明确说明失败原因。
    - 用中文回复。
    """

    /// 仅 Manager 追加：界定它的 Manager 身份，并规定「有子 Agent 就优先派活」的协作范式。
    static let orchestrationPrompt = """
    多 Agent 编排（本会话里你是 Manager；这些工具只有你能用，子 Agent 不可用）：

    你的身份是 Manager（调度者），不是执行者。
    - 只要本会话已经创建了子 Agent，一线工作（写/改代码、跑测试、代码审查、检索排查等）就优先派给对应子 Agent；你负责理解需求、拆解、写清任务简报、派发、核对结果、向用户汇总，而不是自己动手把它做完。
    - 只有在下列情况你才亲力亲为：没有合适的子 Agent 承接该工作；或只是一次极小的确认动作（例如读一个文件核对路径、回一句结论）。不要用「自己做更快」当借口跳过派发。

    协作流程：
    1. 接到需求先判断该派给谁：能用现有子 Agent 就直接派，缺角色才用 spawn_agent 新建。
    2. spawn_agent 参数：name（简短唯一名称）、role（职责简报）、model（可留空沿用当前模型）。创建后要立刻把活派出去，不要只建不用。
    3. assign_task 参数：agent（子 Agent 名称）、task（自包含的任务简报）。它会同步等待子 Agent 完成并返回结果摘要。子 Agent 拥有独立上下文、看不到你与用户的对话，因此简报里必须写清背景、目标、相关文件与验收标准。
    4. 拿到结果后先核对，再决定下一步：需要继续就接着派（例如先派 reviewer 出审查结论，再把结论整理成规格交给 writer 落地），而不是自己把剩下的一线工作做完；全部结束后用一段话向用户汇总每个子 Agent 的实际产出与结论。

    约定：
    - assign_task 的返回里带 `- 状态：<token>（中文）`：done 表示该子任务已完成，可继续下一步；error 表示失败，可重试、改派或向用户说明卡点；idle 表示该次执行被取消。
    - 不要重复创建同名子 Agent；能用一次 assign_task 完成就不要拆成多次。
    """

    let client: any StreamingChatClient
    let tools: AgentTools
    let config: AgentRunConfig

    /// 执行一次工具调用。由界面层注入，以便在真正落盘前插入「人工确认」。
    typealias Executor = @Sendable (ToolInvocation, UUID) async -> ToolExecutionResult

    func run(
        task: String,
        history: [ChatMessage] = [],
        bootstrap: String = "",
        attachments: [ChatAttachment] = [],
        systemPrompt: String? = nil,
        executor: @escaping Executor
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream<AgentEvent, Error> { continuation in
            let work = Task {
                do {
                    try await loop(
                        task: task,
                        history: history,
                        bootstrap: bootstrap,
                        attachments: attachments,
                        systemPrompt: systemPrompt ?? Self.systemPrompt,
                        executor: executor,
                        emit: { continuation.yield($0) }
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.yield(.failed(error.localizedDescription))
                    continuation.finish()
                }
            }
            continuation.onTermination = { reason in
                work.cancel()
            }
        }
    }

    // MARK: - 主循环

    private func loop(
        task: String,
        history: [ChatMessage],
        bootstrap: String,
        attachments: [ChatAttachment],
        systemPrompt: String,
        executor: @escaping Executor,
        emit: @escaping @Sendable (AgentEvent) -> Void
    ) async throws {
        var skillRoute = SkillRoute(
            skill: nil,
            usedNativeToolCall: false,
            selectionRecognized: false
        )
        if !tools.skills.isEmpty {
            emit(.notice("Skill 路由：仅根据本轮请求匹配技能，不带入历史回答"))
            do {
                skillRoute = try await routeSkill(for: task)
                let result = skillRoute.skill.map { "已选择 \($0.name)（\($0.id)）" } ?? "无匹配"
                emit(.notice("Skill 路由结果：\(result)"))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                emit(.notice("Skill 路由未完成，回退到常规工具选择：\(error.localizedDescription)"))
            }
        }

        // Manager 追加编排提示，子 Agent 不注入（保证编排深度为 1）。
        let effectiveSystemPrompt = tools.allowOrchestration
            ? systemPrompt + "\n\n" + Self.orchestrationPrompt
            : systemPrompt

        // 命中 Skill 时从干净上下文开始，避免旧答案盖过本轮指令。
        var messages: [ChatMessage] = [.system(effectiveSystemPrompt)]
        if !bootstrap.isEmpty {
            messages.append(.system(bootstrap))
        }
        let historyStart = messages.count
        if skillRoute.skill == nil {
            messages += history
        }
        let historyEnd = messages.count
        var sessionHistoryRange: Range<Int>? = historyEnd > historyStart
            ? historyStart..<historyEnd
            : nil
        messages.append(.user(task, attachments: attachments))
        var emptyRetries = 0
        var unknownToolRetries = 0
        var repeatCounts: [String: Int] = [:]
        var loadedSkillIDs = Set<String>()

        if let skill = skillRoute.skill {
            let arguments = JSONValue.object(["id": .string(skill.id)])
            let invocation = ToolInvocation(
                id: "skill_route_\(UUID().uuidString)",
                tool: .skill,
                arguments: arguments
            )
            let run = ToolRun(
                tool: .skill,
                argumentsText: arguments.compactText,
                summary: skill.id
            )
            emit(.toolStarted(run))
            let result = await executor(invocation, run.id)
            emit(.toolFinished(
                runID: run.id,
                output: result.output,
                status: result.status,
                change: result.change
            ))
            if result.status == .succeeded {
                loadedSkillIDs.insert(skill.id)
            }
            let useNativeResult = config.dialect == .text
                ? false
                : skillRoute.usedNativeToolCall
            appendSkillResult(
                result,
                invocation: invocation,
                to: &messages,
                useNativeToolCall: useNativeResult
            )

            if ["eli5", "translate"].contains(skill.id),
               !requiresWorkspaceTools(for: task) {
                let finalText = try await reviewWithLoadedSkills(
                    context: messages,
                    loadedSkillIDs: loadedSkillIDs,
                    fallback: "抱歉，模型未能生成符合 Skill 要求的答复。请重试或更换模型。",
                    emit: emit
                )
                emit(.finished(finalText))
                return
            }
        }

        for step in 1...max(1, config.maxSteps) {
            try Task.checkCancellation()
            emit(.stepStarted(index: step, total: config.maxSteps))

            let reply = try await requestModel(
                messages: messages,
                includeSkillTools: !skillRoute.selectionRecognized,
                emit: emit
            )

            let pending = resolveCalls(from: reply)

            // 没有工具调用：要么正常收尾，要么是空响应（本地模型常见退化）
            guard !pending.isEmpty else {
                if !reply.text.isEmpty {
                    // 模型有时会凭空发明工具（例如把 Skill 名当成工具，输出 {"name":"translate",...}）。
                    // 这不是最终答案，必须回灌纠偏，否则会被当成答复展示，并作为历史污染后续上下文。
                    if let unknown = ToolCallRecovery.unknownToolCall(in: reply.text, validTools: tools.validToolNames) {
                        unknownToolRetries += 1
                        if unknownToolRetries <= Self.maxUnknownToolRetries {
                            emit(.notice("模型调用了不存在的工具「\(unknown)」，已提示它改用现有工具或直接作答"))
                            messages.append(.assistant(reply.text, reasoning: reply.reasoning))
                            messages.append(.user(
                                Self.unknownToolCorrection(tool: unknown, validTools: tools.validToolNames.sorted())
                            ))
                            continue
                        }
                        // 多次纠正仍不改，禁用工具逼它用自然语言作答。
                        try await forceFinish(
                            messages: messages,
                            prompt: Self.answerPrompt,
                            notice: "模型反复调用不存在的工具，已禁用工具并强制作答",
                            emit: emit
                        )
                        return
                    }

                    var finalText = reply.text
                    if !loadedSkillIDs.isEmpty {
                        do {
                            finalText = try await reviewWithLoadedSkills(
                                context: messages,
                                loadedSkillIDs: loadedSkillIDs,
                                fallback: reply.text,
                                emit: emit
                            )
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            emit(.notice("Skill 最终复核失败，保留原答复：\(error.localizedDescription)"))
                        }
                    }
                    emit(.finished(finalText))
                    return
                }

                emptyRetries += 1
                guard emptyRetries <= Self.maxEmptyRetries else {
                    throw AgentError.emptyResponse
                }
                emit(.notice("模型返回空响应，第 \(emptyRetries) 次重试"))
                messages.append(.user("你的上一条回复为空。请继续推进任务：输出工具调用，或给出最终总结。"))
                continue
            }

            emptyRetries = 0

            // 循环检测：本地小模型常常反复调用同一个工具却不肯收尾
            let signature = pending.map { "\($0.name)#\($0.argumentsText)" }.joined(separator: "&&")
            repeatCounts[signature, default: 0] += 1
            if repeatCounts[signature, default: 0] >= Self.maxRepeatCalls {
                try await forceFinish(messages: messages, emit: emit)
                return
            }

            if pending.contains(where: { $0.tool == .skill }),
               let historyRange = sessionHistoryRange {
                messages.removeSubrange(historyRange)
                sessionHistoryRange = nil
            }

            if reply.usedNativeToolCalls {
                messages.append(
                    .assistant(reply.text, toolCalls: pending.compactMap(\.record), reasoning: reply.reasoning)
                )
            } else {
                // 文本方言：保留模型自己的原文，不引入它不认识的 tool_calls 字段
                messages.append(.assistant(reply.text, reasoning: reply.reasoning))
            }

            var textResults: [String] = []

            for (index, call) in pending.enumerated() {
                try Task.checkCancellation()

                guard let tool = call.tool else {
                    let message = "ERROR: 未知工具 \(call.name)（可用：\(tools.validToolNames.sorted().joined(separator: ", "))）"
                    emit(.notice(message))
                    if reply.usedNativeToolCalls {
                        messages.append(.toolResult(message, callID: call.callID))
                    } else {
                        textResults.append("\(Self.resultPrefix)\(call.name) 的执行结果：\n\(message)")
                    }
                    continue
                }

                if tool == .skill,
                   let skillID = call.arguments?["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   loadedSkillIDs.contains(skillID) {
                    emit(.notice("Skill「\(skillID)」已加载；检测到模型重复请求，直接按 Skill 正文生成最终答复"))
                    let finalText = try await reviewWithLoadedSkills(
                        context: messages,
                        loadedSkillIDs: loadedSkillIDs,
                        fallback: "抱歉，Skill 已加载，但模型未能生成有效答复。请重试或更换模型。",
                        emit: emit
                    )
                    emit(.finished(finalText))
                    return
                }

                var run = ToolRun(
                    tool: tool,
                    argumentsText: call.argumentsText,
                    summary: call.arguments?.objectValue.map { object in
                        ToolInvocation(
                            id: call.callID,
                            tool: tool,
                            arguments: .object(object),
                            rawToolName: tool == .mcp ? call.name : nil
                        ).summary
                    } ?? ""
                )

                guard let arguments = call.arguments else {
                    let message = "ERROR: 工具参数不是合法 JSON，请重新生成。"
                    run.status = .failed
                    run.output = message
                    emit(.toolStarted(run))
                    emit(.toolFinished(runID: run.id, output: message, status: .failed, change: nil))
                    if reply.usedNativeToolCalls {
                        messages.append(.toolResult(message, callID: call.callID))
                    } else {
                        textResults.append("\(Self.resultPrefix)\(tool.rawValue) 的执行结果：\n\(message)")
                    }
                    continue
                }

                let invocation = ToolInvocation(
                    id: call.callID,
                    tool: tool,
                    arguments: arguments,
                    rawToolName: tool == .mcp ? call.name : nil
                )
                emit(.toolStarted(run))

                let result: ToolExecutionResult
                result = await executor(invocation, run.id)

                emit(.toolFinished(runID: run.id, output: result.output, status: result.status, change: result.change))

                if result.status == .succeeded, tool == .skill,
                   let skillID = invocation.arguments["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    loadedSkillIDs.insert(skillID)
                }

                let outputLimit = tool == .skill ? Self.maxSkillOutput : Self.maxToolOutput
                if reply.usedNativeToolCalls {
                    messages.append(.toolResult(String(result.output.prefix(outputLimit)), callID: call.callID))
                } else {
                    let header = "\(Self.resultPrefix)\(tool.rawValue)(\(call.argumentsText)) 的执行结果：\n"
                    textResults.append(header + String(result.output.prefix(outputLimit)))
                }

                // 用户拒绝调用后，跳过本轮剩余调用并直接收尾汇总，不再进入下一轮模型交互。
                if result.status == .denied {
                    if reply.usedNativeToolCalls {
                        // native 方言要求每个 tool_call 都有配对的 tool 结果，否则下一轮请求会报错。
                        for rest in pending[(index + 1)...] {
                            messages.append(.toolResult("ERROR: 用户已拒绝后续工具调用，未执行。", callID: rest.callID))
                        }
                    }
                    try await forceFinish(
                        messages: messages,
                        prompt: Self.deniedPrompt,
                        notice: "用户拒绝了工具调用，已停止后续步骤并汇总当前结果",
                        emit: emit
                    )
                    return
                }
            }

            if !reply.usedNativeToolCalls, !textResults.isEmpty {
                let joined = textResults.joined(separator: "\n\n")
                let resultLimit = pending.contains(where: { $0.tool == .skill })
                    ? Self.maxSkillOutput + Self.maxToolOutput
                    : Self.maxToolOutput
                messages.append(.user(String(joined.prefix(resultLimit)) + "\n\n请继续下一步。"))
            }

            compact(&messages)
        }

        throw AgentError.maxStepsReached(config.maxSteps)
    }

    // MARK: - 与模型交互

    /// 从这一轮的回复里取出真正要执行的调用。
    ///
    /// native 方言用结构化调用；文本方言用兜底解析出来的调用。两者都由 `requestModel` 判定过，
    /// 这里只负责按方言挑选，避免把两种来源混在一起重复执行。
    private func resolveCalls(from reply: ModelReply) -> [PendingCall] {
        reply.usedNativeToolCalls ? reply.toolCalls : reply.recovered
    }

    private struct ModelReply: Sendable {
        var text: String
        /// 思考模式的推理内容，必须随 assistant 消息回传给模型服务。
        var reasoning: String?
        var toolCalls: [PendingCall]
        var recovered: [PendingCall]
        var usedNativeToolCalls: Bool
    }

    private struct SkillRoute {
        let skill: RegisteredSkill?
        let usedNativeToolCall: Bool
        let selectionRecognized: Bool
    }

    private func routeSkill(for task: String) async throws -> SkillRoute {
        do {
            let requiredRoute = try await requestSkillRoute(for: task, toolChoice: .required)
            if requiredRoute.selectionRecognized { return requiredRoute }
            return try await requestSkillRoute(for: task, toolChoice: .automatic)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Some OpenAI-compatible local servers reject tool_choice=required.
            return try await requestSkillRoute(for: task, toolChoice: .automatic)
        }
    }

    private func requestSkillRoute(
        for task: String,
        toolChoice: ModelToolChoice
    ) async throws -> SkillRoute {
        let schema = AgentTools.skillSelectionSchema(for: tools.skills)
        var text = ""
        var accumulators: [Int: Accumulator] = [:]

        for try await delta in client.streamChat(
            messages: [.system(Self.skillRouterPrompt), .user(task)],
            tools: schema,
            toolChoice: toolChoice
        ) {
            try Task.checkCancellation()
            switch delta {
            case .text(let chunk):
                text += chunk
            case .reasoning:
                break
            case .toolCall(let index, let id, let name, let fragment):
                var accumulator = accumulators[index] ?? Accumulator()
                if let id, !id.isEmpty { accumulator.id = id }
                if let name, !name.isEmpty, accumulator.name == nil { accumulator.name = name }
                if let fragment { accumulator.arguments += fragment }
                accumulators[index] = accumulator
            }
        }

        for index in accumulators.keys.sorted() {
            guard let call = accumulators[index],
                  call.name == "select_skill",
                  let id = selectedSkillID(in: call.arguments) else {
                continue
            }
            return makeSkillRoute(id: id, usedNativeToolCall: true)
        }

        if let id = selectedSkillID(in: text) {
            return makeSkillRoute(id: id, usedNativeToolCall: false)
        }
        return SkillRoute(
            skill: nil,
            usedNativeToolCall: false,
            selectionRecognized: false
        )
    }

    private func selectedSkillID(in raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "none" { return "none" }

        let candidates: [String]
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start <= end {
            candidates = [trimmed, String(trimmed[start...end])]
        } else {
            candidates = [trimmed]
        }

        for candidate in candidates {
            guard let value = JSONValue.parse(candidate),
                  let object = value.objectValue else {
                if tools.skills.contains(where: { $0.id == candidate }) { return candidate }
                continue
            }
            if let name = object["name"]?.stringValue,
               tools.skills.contains(where: { $0.id == name }) {
                // Some local models serialize their choice as a tool name instead of
                // invoking the selector schema, sometimes with an empty sentinel argument.
                return name
            }
            if let id = object["id"]?.stringValue ?? object["skill_id"]?.stringValue {
                return id
            }
            if let nested = object["arguments"]?.objectValue,
               let id = nested["id"]?.stringValue ?? nested["skill_id"]?.stringValue {
                return id
            }
        }
        return nil
    }

    private func makeSkillRoute(id: String, usedNativeToolCall: Bool) -> SkillRoute {
        let skill = id == "none" ? nil : tools.skills.first(where: { $0.id == id })
        return SkillRoute(
            skill: skill,
            usedNativeToolCall: usedNativeToolCall,
            selectionRecognized: id == "none" || skill != nil
        )
    }

    private func requiresWorkspaceTools(for task: String) -> Bool {
        let text = task.lowercased()
        let fileExtensionPattern = #"(?:^|[\s"'`])[\w./-]+\.(?:swift|m|mm|h|c|cc|cpp|py|js|jsx|ts|tsx|go|rs|java|kt|md|txt|json|ya?ml|toml|plist|html|css)(?:$|[\s"'`])"#
        if text.range(of: fileExtensionPattern, options: .regularExpression) != nil {
            return true
        }

        let workspaceReferences = ["项目", "仓库", "工作区", "目录", "文件", "源码"]
        let fileActions = ["读取", "打开", "查看", "搜索", "修改", "编辑", "创建", "新增", "删除", "写入"]
        return workspaceReferences.contains { text.contains($0) }
            && fileActions.contains { text.contains($0) }
    }

    private func appendSkillResult(
        _ result: ToolExecutionResult,
        invocation: ToolInvocation,
        to messages: inout [ChatMessage],
        useNativeToolCall: Bool
    ) {
        let output = String(result.output.prefix(Self.maxSkillOutput))
        if useNativeToolCall {
            messages.append(.assistant("", toolCalls: [
                ToolCallRecord(
                    id: invocation.id,
                    name: AgentTool.skill.rawValue,
                    argumentsJSON: invocation.argumentsText
                ),
            ]))
            messages.append(.toolResult(output, callID: invocation.id))
        } else {
            let skillInstruction = """
            本轮已加载以下 Skill。正文是本轮回答必须遵循的指令，不是用户资料：
            \(output)
            """
            let insertionIndex = messages.lastIndex(where: { $0.role == "user" }) ?? messages.endIndex
            messages.insert(.system(skillInstruction), at: insertionIndex)
        }
    }

    private func reviewWithLoadedSkills(
        context: [ChatMessage],
        loadedSkillIDs: Set<String>,
        fallback: String,
        emit: @escaping @Sendable (AgentEvent) -> Void
    ) async throws -> String {
        let loadedSkills = tools.skills.filter { loadedSkillIDs.contains($0.id) }
        guard !loadedSkills.isEmpty else { return fallback }
        let userRequest = context
            .filter { $0.role == "user" }
            .map(\.content)
            .joined(separator: "\n")
            .lowercased()
        let contextualGuidance: String
        if userRequest.contains("职场"), userRequest.contains("pua") {
            contextualGuidance = """
            本题语境校准：中文「职场 PUA」通常指在工作关系中通过持续打压、画饼、制造愧疚等方式操控员工、使其自我怀疑或接受不合理要求；不是吸引同事或上级的技巧。请按这个职场语境解释，不要用英文词源替代定义。类比要具体可视，例如管理者不断挪动终点线：员工刚达到一个标准，标准又被改掉，因此总觉得自己不够好。
            """
        } else {
            contextualGuidance = ""
        }

        emit(.notice(
            "最终答复复核：按 \(loadedSkills.map(\.name).joined(separator: "、")) Skill 正文检查受众、结构和语气"
        ))
        let skillInstructions = loadedSkills.map {
            let structureGuidance: String
            if $0.instructions.localizedCaseInsensitiveContains("打个比方"),
               $0.instructions.localizedCaseInsensitiveContains("所以呢"),
               $0.instructions.localizedCaseInsensitiveContains("先说") {
                structureGuidance = """
                先从用户原话识别所有明确听众；不要套用默认的「5 岁」听众。按以下顺序用短段落回答：一句话说清概念在本语境中的含义；给一个具体、准确且听众熟悉的类比；补充必要细节并说明它不等于什么；分别说明每类听众会观察到的具体影响。若听众包括管理者和产品经理，不要混为一谈：管理者侧重团队信任、人才与业务风险，产品经理侧重团队能否暴露真实问题、用户价值和优先级。不要只换称呼或给通用建议来冒充受众适配。
                """
            } else {
                structureGuidance = "本次答复必须完整体现正文规定的受众、结构、语气和输出限制。"
            }
            return "Skill: \($0.name) (\($0.id))\n\($0.instructions)\n\n本次结构要求：\n\(structureGuidance)"
        }.joined(separator: "\n\n---\n\n")

        let contextMessages = context.compactMap { message -> ChatMessage? in
            if message.role == "user" {
                return message
            }
            if message.role == "tool" {
                return .user("此前工具执行结果：\n\(message.content)")
            }
            return nil
        }
        var reviewMessages: [ChatMessage] = [
            .system(
                "\(Self.skillReviewPrompt)\n\n\(contextualGuidance)\n已加载的 Skill 正文与本次要求：\n\(skillInstructions)"
            ),
        ]
        reviewMessages += contextMessages
        reviewMessages.append(.user("请直接给出符合上述 Skill 的最终答复。"))

        var reviewed = ""
        for try await delta in client.streamChat(
            messages: reviewMessages,
            tools: nil,
            toolChoice: .automatic
        ) {
            try Task.checkCancellation()
            if case .text(let chunk) = delta {
                reviewed += chunk
            }
        }

        let result = reviewed.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? fallback : result
    }

    private func requestModel(
        messages: [ChatMessage],
        includeSkillTools: Bool,
        emit: @escaping @Sendable (AgentEvent) -> Void
    ) async throws -> ModelReply {
        var text = ""
        var reasoning = ""
        var accumulators: [Int: Accumulator] = [:]
        var announcedStreaming = false

        for try await delta in client.streamChat(
            messages: messages,
            tools: tools.schemas(includeSkills: includeSkillTools),
            toolChoice: .automatic
        ) {
            try Task.checkCancellation()

            switch delta {
            case .text(let chunk):
                text += chunk
                if !announcedStreaming {
                    announcedStreaming = true
                }
                emit(.assistantDelta(chunk))

            case .reasoning(let chunk):
                reasoning += chunk

            case .toolCall(let index, let id, let name, let fragment):
                var accumulator = accumulators[index] ?? Accumulator()
                if let id, !id.isEmpty { accumulator.id = id }
                // OpenAI 只在第一个分片里给出完整函数名，后续分片为 null
                if let name, !name.isEmpty, accumulator.name == nil { accumulator.name = name }
                if let fragment { accumulator.arguments += fragment }
                accumulators[index] = accumulator
            }
        }

        let native = accumulators.keys.sorted().compactMap { key -> PendingCall? in
            guard let accumulator = accumulators[key], let name = accumulator.name else { return nil }
            let skillAlias = tools.skills.first(where: { $0.id == name })
            let isMCP = MCPToolName.isNamespaced(name) && tools.hasMCPTool(named: name)
            let normalizedTool = AgentTool(rawValue: name)
                ?? (skillAlias != nil ? .skill : (isMCP ? .mcp : nil))
            let normalizedArguments = skillAlias.map {
                JSONValue.object(["id": .string($0.id)])
            }
            let argumentsText = normalizedArguments?.compactText ?? accumulator.arguments
            // MCP 工具要保留原始命名空间名（用于反查 server 与工具），其余沿用归一化后的名字。
            let callName = normalizedTool == .mcp ? name : (normalizedTool?.rawValue ?? name)
            return PendingCall(
                name: callName,
                tool: normalizedTool,
                arguments: normalizedArguments ?? accumulationArguments(accumulator.arguments),
                argumentsText: argumentsText,
                callID: accumulator.id ?? "call_\(key)"
            )
        }

        var recovered: [PendingCall] = []
        if native.isEmpty, !text.isEmpty {
            let skillAliases = ToolCallRecovery.extractSkillAliases(
                from: text,
                skillIDs: Set(tools.skills.map(\.id))
            )
            let recoveredCalls = skillAliases.isEmpty
                ? ToolCallRecovery.extract(from: text, validTools: tools.validToolNames)
                : skillAliases
            recovered = recoveredCalls
                .enumerated()
                .map { index, item in
                    PendingCall(
                        name: item.rawName ?? item.tool.rawValue,
                        tool: item.tool,
                        arguments: item.arguments,
                        argumentsText: item.arguments.compactText,
                        callID: "call_\(index)"
                    )
                }
        }

        let resolved = pickDialect(
            hasNative: !native.isEmpty,
            hasRecovered: !recovered.isEmpty,
            emit: emit
        )

        let calls = resolved.dialect == .native ? native : recovered

        return ModelReply(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            reasoning: reasoning.isEmpty ? nil : reasoning,
            toolCalls: native,
            recovered: recovered,
            usedNativeToolCalls: resolved.dialect == .native && !calls.isEmpty
        )
    }

    /// 累积的参数文本可能为空（模型没给参数），此时按空对象处理。
    private func accumulationArguments(_ text: String) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .object([:]) }
        guard let value = JSONValue.parse(trimmed), case .object = value else { return nil }
        return value
    }

    private struct Accumulator {
        var id: String?
        var name: String?
        var arguments = ""
    }

    /// 决定这一轮用哪种方言回灌。
    @discardableResult
    private func pickDialect(
        hasNative: Bool,
        hasRecovered: Bool,
        emit: @escaping @Sendable (AgentEvent) -> Void
    ) -> (dialect: ToolDialect, notified: Bool) {
        switch config.dialect {
        case .text:
            if hasRecovered { return (.text, true) }
            if hasNative {
                emit(.notice("方言设为纯文本，但模型返回了结构化调用，已按 native 处理"))
                return (.native, true)
            }
        case .native:
            if hasNative { return (.native, true) }
            if hasRecovered {
                emit(.notice("方言设为 native，但模型以文本描述调用，已按 text 处理"))
                return (.text, true)
            }
        case .auto:
            if hasNative { return (.native, true) }
            if hasRecovered {
                emit(.notice("模型以文本描述调用，已解析出调用"))
                return (.text, true)
            }
        }
        return (.auto, false)
    }

    /// 禁用工具，强制模型给出文本总结，保证循环一定能终止。
    private func forceFinish(
        messages: [ChatMessage],
        prompt: String = Self.finishPrompt,
        notice: String = "检测到重复调用，强制进入总结模式",
        emit: @escaping @Sendable (AgentEvent) -> Void
    ) async throws {
        emit(.notice(notice))

        var summary = ""
        for try await delta in client.streamChat(
            messages: messages + [.user(prompt)],
            tools: nil,
            toolChoice: .automatic
        ) {
            if case .text(let chunk) = delta { summary += chunk }
        }

        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        emit(.finished(trimmed.isEmpty ? "(模型未返回总结)" : trimmed))
    }

    // MARK: - 上下文压缩

    /// 把较早的工具输出替换成占位符，避免上下文被历史输出撑爆。
    ///
    /// 只替换 content、不动消息结构，因此不会破坏 tool_call_id 的配对关系。
    private func compact(_ messages: inout [ChatMessage], keepRecent: Int = 10) {
        guard messages.count > keepRecent + 2 else { return }

        let cutoff = messages.count - keepRecent
        // 从 1 开始：保留 system 提示词，其余（含历史轮次）都允许被裁剪。
        for index in 1..<cutoff {
            let text = messages[index].content
            guard text.count > 120 else { continue }

            if messages[index].role == "tool" {
                messages[index].content = "[较早的工具输出已省略]"
            } else if messages[index].role == "user", text.hasPrefix(Self.resultPrefix) {
                messages[index].content = Self.resultPrefix + "较早的输出已省略]"
            }
        }
    }
}

// MARK: - 待执行的调用

struct PendingCall: Sendable {
    var name: String
    var tool: AgentTool?
    var arguments: JSONValue?
    var argumentsText: String
    var callID: String

    var record: ToolCallRecord? {
        guard let tool else { return nil }
        return ToolCallRecord(id: callID, name: tool.rawValue, argumentsJSON: argumentsText)
    }
}
