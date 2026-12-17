import Foundation

/// 流式增量。
enum StreamDelta: Sendable {
    case text(String)
    case reasoning(String)
    case toolCall(index: Int, id: String?, name: String?, argumentsFragment: String?)
}

enum ModelToolChoice: String, Sendable {
    case automatic = "auto"
    case required = "required"
}

protocol StreamingChatClient: Sendable {
    func streamChat(
        messages: [ChatMessage],
        tools: [[String: Any]]?,
        toolChoice: ModelToolChoice
    ) -> AsyncThrowingStream<StreamDelta, Error>
}

/// 任意 OpenAI 兼容服务的客户端。
///
/// 只依赖 `/v1/chat/completions` 与 `/v1/models` 两个事实标准接口，
/// 因此换 Ollama / LM Studio / llama.cpp / vLLM / 云端 API 都只是改一个地址。
struct LLMClient: StreamingChatClient, Sendable {
    var baseURL: String
    var apiKey: String
    var model: String
    var timeout: TimeInterval = 300
    var temperature: Double = 0.1

    private var normalizedBase: String {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    // MARK: - 模型列表

    func listModels() async throws -> [RemoteModel] {
        guard let url = URL(string: normalizedBase + "/models") else {
            throw AgentError.badURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = min(timeout, 20)
        authorize(&request)

        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AgentError.http(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        // OpenAI 兼容服务用 data[]，少数服务用 models[]；两者结构一致。
        let entries = (root["data"] as? [[String: Any]]) ?? (root["models"] as? [[String: Any]]) ?? []
        return entries
            .compactMap(Self.remoteModel(from:))
            .sorted { $0.id < $1.id }
    }

    /// 解析一条模型记录：`id` 用于请求，`name`/badge 用于展示，`input_modalities` 用于能力预判。
    private static func remoteModel(from entry: [String: Any]) -> RemoteModel? {
        guard let id = (entry["id"] as? String) ?? (entry["name"] as? String), !id.isEmpty else {
            return nil
        }
        let title = entry["name"] as? String
        let badge = ((entry["client_metadata"] as? [String: Any])?["deepseek-harness"] as? [String: Any])?["badge"] as? [String: Any]
        // 未声明模态的服务按纯文本处理；声明了就按声明值，供附件内联前预判。
        let modalities = entry["input_modalities"] as? [String] ?? ["text"]
        return RemoteModel(id: id, title: title, badge: badge?["text"] as? String, inputModalities: modalities)
    }

    // MARK: - 流式对话

    func streamChat(
        messages: [ChatMessage],
        tools: [[String: Any]]?,
        toolChoice: ModelToolChoice
    ) -> AsyncThrowingStream<StreamDelta, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await performStream(
                        messages,
                        tools: tools,
                        toolChoice: toolChoice,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func performStream(
_ messages: [ChatMessage],
        tools: [[String: Any]]?,
        toolChoice: ModelToolChoice,
        continuation: AsyncThrowingStream<StreamDelta, Error>.Continuation
    ) async throws {
        guard let url = URL(string: normalizedBase + "/chat/completions") else {
            throw AgentError.badURL(baseURL)
        }

        do {
            try await consumeStream(
                url: url,
                messages: messages,
                tools: tools,
                toolChoice: toolChoice,
                forceReasoning: false,
                continuation: continuation
            )
        } catch let error as AgentError {
            // 自愈：思考类模型在带 tools 时要求「有 tool_calls 的 assistant 消息」回传
            // reasoning_content，缺失会被 400 拒绝。这里不依赖具体服务商名称或错误文案，
            // 只要请求里确实存在这种缺字段的消息，就补齐后重试一次——覆盖任意同类模型。
            guard case .http(let status, _) = error,
                  status == 400,
                  needsReasoningEcho(in: messages, carriesTools: !(tools ?? []).isEmpty) else {
                throw error
            }
            try await consumeStream(
                url: url,
                messages: messages,
                tools: tools,
                toolChoice: toolChoice,
                forceReasoning: true,
                continuation: continuation
            )
        }
    }

    /// 请求里是否存在「带 `tool_calls` 但缺 `reasoning_content`」的 assistant 消息。
    /// 存在即说明可能命中思考类模型「必须回传推理内容」的校验，值得补齐后重试一次。
    private func needsReasoningEcho(in messages: [ChatMessage], carriesTools: Bool) -> Bool {
        guard carriesTools else { return false }
        return messages.contains {
            $0.role == "assistant" && $0.reasoningContent == nil && !$0.toolCalls.isEmpty
        }
    }

    private func consumeStream(
        url: URL,
        messages: [ChatMessage],
        tools: [[String: Any]]?,
        toolChoice: ModelToolChoice,
        forceReasoning: Bool,
        continuation: AsyncThrowingStream<StreamDelta, Error>.Continuation
    ) async throws {
        var body: [String: Any] = [
            "model": model,
            "messages": wireMessages(
                from: messages,
                carriesTools: !(tools ?? []).isEmpty,
                forceReasoning: forceReasoning
            ),
            "temperature": temperature,
            "stream": true,
        ]
        if let tools, !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = toolChoice.rawValue
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        authorize(&request)

        let (bytes, response) = try await openStream(request)

        guard let http = response as? HTTPURLResponse else {
            throw AgentError.transport("响应不是 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            var text = ""
            for try await line in bytes.lines {
                text += line
                if text.count > 800 { break }
            }
            throw AgentError.http(status: http.statusCode, body: text)
        }

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }

            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty { continue }
            if payload == "[DONE]" { break }

            guard let data = payload.data(using: .utf8),
                  let envelope = try? JSONDecoder().decode(ChunkEnvelope.self, from: data),
                  let delta = envelope.choices?.first?.delta else {
                continue
            }

            if let reasoning = delta.reasoningContent, !reasoning.isEmpty {
                continuation.yield(.reasoning(reasoning))
            }

            if let content = delta.content, !content.isEmpty {
                continuation.yield(.text(content))
            }

            for call in delta.toolCalls ?? [] {
                continuation.yield(
                    .toolCall(
                        index: call.index ?? 0,
                        id: call.id,
                        name: call.function?.name,
                        argumentsFragment: call.function?.arguments
                    )
                )
            }
        }
    }

    // MARK: - 底层

    /// 当前服务是否属于「思考类」模型：它们会返回 `reasoning_content`，且只要请求带 `tools`，
    /// 就必须把推理内容原样回传。当地址/模型名能识别出这一类时，即使本轮还没观察到推理内容，
    /// 也给带 `tool_calls` 的 assistant 消息补上该字段，省去一次被拒后的重试。
    ///
    /// 只列「推理内容回传」特征明确的家族；泛托管平台（如 DashScope / SiliconFlow）不预置，
    /// 交给「已观察到推理」与 400 自愈兜底，避免向不需要该字段的服务塞入未知字段。
    private var usesReasoningContract: Bool {
        let base = normalizedBase.lowercased()
        let name = model.lowercased()
        let families = [
            "deepseek", "reasoner", "reasoning", "thinking",
            "moonshot", "kimi", "glm", "bigmodel", "zhipu", "qwen3", "qwq",
        ]
        return families.contains { base.contains($0) || name.contains($0) }
    }

    /// 构造请求体里的 messages。
    ///
    /// 思考类模型（DeepSeek / Kimi / GLM / Qwen3 …）的通行约定：只要请求带 `tools`，凡是
    /// 带 `tool_calls` 的 assistant 消息都必须回传 `reasoning_content`，缺失就返回 400
    /// （`The reasoning_content in the thinking mode must be passed back to the API.`）。
    /// 一旦在本轮上下文里观察到推理内容，其余 assistant 消息也一并补齐，满足「所有历史轮次都要回传」。
    /// `forceReasoning` 由首次 400 自愈触发，用于覆盖未列入已知名单的同类服务。
    private func wireMessages(
        from messages: [ChatMessage],
        carriesTools: Bool,
        forceReasoning: Bool
    ) -> [[String: Any]] {
        let wires = messages.map(\.wireValue)
        guard carriesTools else { return wires }

        let hasReasoning = wires.contains { $0["reasoning_content"] != nil }
        guard hasReasoning || forceReasoning || usesReasoningContract else { return wires }

        return wires.map { wire in
            guard (wire["role"] as? String) == "assistant", wire["reasoning_content"] == nil else {
                return wire
            }
            // 带工具调用的一定要补；其余仅在已观察到推理时补。
            guard wire["tool_calls"] != nil || hasReasoning else { return wire }
            var patched = wire
            patched["reasoning_content"] = ""
            return patched
        }
    }

    private func authorize(_ request: inout URLRequest) {
        guard !apiKey.isEmpty else { return }
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw AgentError.transport(error.localizedDescription)
        }
    }

    /// 单独抽出来是为了把连接阶段的 URLError 统一翻译成可读提示。
    private func openStream(_ request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do {
            return try await URLSession.shared.bytes(for: request)
        } catch let error as URLError {
            throw AgentError.transport(error.localizedDescription)
        }
    }
}

// MARK: - SSE 报文

private struct ChunkEnvelope: Decodable {
    struct Choice: Decodable {
        let delta: Delta?
    }

    struct Delta: Decodable {
        let content: String?
        let reasoningContent: String?
        let toolCalls: [ToolCallDelta]?

        enum CodingKeys: String, CodingKey {
            case content
            case reasoningContent = "reasoning_content"
            case toolCalls = "tool_calls"
        }
    }

    struct ToolCallDelta: Decodable {
        let index: Int?
        let id: String?
        let function: FunctionDelta?
    }

    struct FunctionDelta: Decodable {
        let name: String?
        let arguments: String?
    }

    let choices: [Choice]?
}
