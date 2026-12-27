import AppKit
import MarkdownUI
import SwiftUI

// MARK: - 转录列表

/// 中间栏主体：把 `TranscriptItem` 序列渲染成对话流。
struct TranscriptView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if vm.transcript.isEmpty && !vm.isRunning {
                        EmptyHint()
                    }
                    ForEach(vm.transcript) { item in
                        TranscriptItemRow(item: item, vm: vm).id(item.id)
                    }
                    if vm.isRunning {
                        ProgressStatusCard(title: vm.runPhaseTitle, detail: vm.runPhaseDetail)
                            .id("running-status")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .onChange(of: vm.scrollTick) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    if vm.isRunning {
                        proxy.scrollTo("running-status", anchor: .bottom)
                    } else if let last = vm.transcript.last?.id {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// 转录渲染风格。主会话保持「黑盒」——只留用户输入与最终结果，过程走运行日志；
/// 子 Agent 面板则用来观察执行过程。
enum TranscriptStyle {
    case conversation
    case process
}

/// 只渲染转录列表本身（不含滚动容器与运行状态卡片），供分屏中的子 Agent 面板复用。
struct TranscriptListView: View {
    let items: [TranscriptItem]
    @Bindable var vm: AppViewModel
    var style: TranscriptStyle = .conversation

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            if items.isEmpty {
                Text(style == .process ? "还没有执行记录。" : "还没有记录。")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 12)
            }
            ForEach(items) { item in
                TranscriptItemRow(item: item, vm: vm, style: style).id(item.id)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

/// 单条转录的渲染：主会话与子 Agent 面板共用同一套外观，按 `style` 决定过程细节是否可见。
struct TranscriptItemRow: View {
    let item: TranscriptItem
    @Bindable var vm: AppViewModel
    var style: TranscriptStyle = .conversation

    var body: some View {
        switch item.kind {
        case .user(let text):
            // 子 Agent 面板里的用户消息其实是 Manager 的派发简报，属于内部编排：
            // 对用户黑盒（不显示），只在运行日志里回溯。
            if style == .conversation {
                MessageBubble(
                    text: text,
                    attachments: item.attachments,
                    roleTitle: "你",
                    symbol: "person.fill",
                    tint: .accentColor,
                    alignTrailing: true
                )
            }
        case .assistant(let text):
            // 模型中间输出：主会话隐藏；子 Agent 面板折叠展示，避免面板过长。
            if style == .process {
                CollapsibleStepRow(title: "模型输出", symbol: "text.bubble", text: text)
            }
        case .thinking:
            EmptyView()
        case .tool(let run):
            // 工具调用属于执行过程：只在子 Agent 面板里以卡片呈现。
            if style == .process {
                ToolCard(run: run)
            }
        case .notice(let text):
            // 阶段提示（技能路由/加载、回退等）：子 Agent 面板里的关键节点反馈。
            if style == .process {
                NoticeRow(text: text, symbol: "info.circle", tint: .orange)
            }
        case .error(let text):
            ResultCard(vm: vm, title: "执行失败", text: text, tint: .red, isError: true)
        case .summary(let text):
            ResultCard(vm: vm, title: "执行结果", text: text, tint: .green, isError: false)
        }
    }
}

private struct EmptyHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Hawk", systemImage: "sparkles")
                .font(.title3.weight(.semibold))
            Text("在左侧选择工作区，必要时打开设置，然后直接发送你的需求。")
                .foregroundStyle(.secondary)
            Text("执行过程中只展示当前状态，结束后给出结果摘要；完整过程可在「查看日志」里回溯。")
                .font(.callout)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 32)
    }
}

// MARK: - 气泡

private struct MessageBubble: View {
    let text: String
    var attachments: [ChatAttachment] = []
    let roleTitle: String
    let symbol: String
    let tint: Color
    let alignTrailing: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if alignTrailing { Spacer(minLength: 60) }

            if alignTrailing {
                content
            } else {
                avatar
                content
                Spacer(minLength: 60)
            }

            if alignTrailing { avatar }
        }
    }

    private var avatar: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 24, height: 24)
            .background(Circle().fill(tint.opacity(0.12)))
    }

    private var content: some View {
        VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 6) {
                if alignTrailing { CopyButton(text: text) }
                Text(roleTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                if !alignTrailing { CopyButton(text: text) }
            }

            if !attachments.isEmpty {
                attachmentGrid
            }

            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(tint.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                    )
            }
        }
    }

    /// 附件缩略图：图片展示缩略图，其他模态退化为带图标的名字/路径 chip。
    private var attachmentGrid: some View {
        HStack(spacing: 6) {
            ForEach(attachments) { attachment in
                if let thumbnail = attachment.thumbnail,
                   let data = Data(base64Encoded: thumbnail),
                   let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                } else {
                    let isDirectory = attachment.mimeType == "inode/directory"
                    HStack(spacing: 6) {
                        Image(systemName: isDirectory ? "folder.fill" : "doc.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(isDirectory ? .blue : .purple)
                        Text(attachment.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(tint.opacity(0.10))
                    )
                    .help(attachment.name)
                }
            }
        }
    }
}

/// 可折叠的阶段行：默认只显示一行标题 + 摘要，点击展开全文。
/// 用于子 Agent 面板里的「模型输出」等中间细节，兼顾信息密度与可回溯。
private struct CollapsibleStepRow: View {
    let title: String
    let symbol: String
    let text: String
    @State private var expanded = false

    private var preview: String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.tertiary)

                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)

                    Text(title)
                        .font(.system(size: 12, weight: .semibold))

                    Text(preview)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
    }
}

private struct NoticeRow: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.08)))
    }
}

private struct ProgressStatusCard: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct ResultCard: View {
    @Bindable var vm: AppViewModel
    let title: String
    let text: String
    let tint: Color
    let isError: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: isError ? "xmark.octagon.fill" : "checkmark.seal.fill")
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }

            ForEach(ResultBlock.parse(text)) { block in
                switch block.kind {
                case .text(let content):
                    textBlock(content)
                case .code(let content, let language):
                    codeBlock(content, language: language)
                }
            }

            actionBar
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.22), lineWidth: 1))
    }

    private func textBlock(_ content: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ResultTextSegment.parse(content)) { segment in
                switch segment.kind {
                case .markdown(let markdown):
                    Markdown(markdown)
                        .markdownTheme(.hawk)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .file(let action, let path):
                    FileResultRow(action: action, path: path, tint: tint)
                }
            }
        }
    }

    private func codeBlock(_ content: String, language: String?) -> some View {
        CodeBlockView(content: content, language: language)
    }

    /// 底部操作条：复制全部内容 / 追加到输入框。
    private var actionBar: some View {
        HStack(spacing: 4) {
            CopyButton(text: text)

            Button {
                appendToInput()
            } label: {
                Label("引用到输入框", systemImage: "plus")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("把这段结果追加到输入框，便于追问或引用")

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private func appendToInput() {
        let quote = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        if vm.taskInput.isEmpty {
            vm.taskInput = quote + "\n\n"
        } else {
            vm.taskInput += "\n\n" + quote + "\n\n"
        }
    }
}

/// 把结果文本切成「Markdown 段落」与「可点击的文件变更行」。
/// 前者交给 MarkdownUI 渲染，后者保留原有的「在 Finder 中定位」交互。
private struct ResultTextSegment: Identifiable {
    enum Kind {
        case markdown(String)
        case file(action: String, path: String)
    }

    let id = UUID()
    let kind: Kind

    static func parse(_ content: String) -> [ResultTextSegment] {
        var segments: [ResultTextSegment] = []
        var buffer: [String] = []

        func flush() {
            let text = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeAll()
            if !text.isEmpty {
                segments.append(ResultTextSegment(kind: .markdown(text)))
            }
        }

        for line in content.components(separatedBy: "\n") {
            if let file = parseFileResult(line) {
                flush()
                segments.append(ResultTextSegment(kind: .file(action: file.action, path: file.path)))
            } else {
                buffer.append(isSectionTitle(line) ? "**\(line)**" : line)
            }
        }
        flush()
        return segments
    }

    private static func isSectionTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // 已是 Markdown 标题（# 开头）时交回 MarkdownUI 处理，避免被包成 `**## …**` 而显示原始符号。
        if trimmed.hasPrefix("#") { return false }
        return trimmed.hasSuffix("：") && !isBullet(trimmed)
    }

    private static func isBullet(_ text: String) -> Bool {
        text.hasPrefix("- ") || text.hasPrefix("* ") || text.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
    }

    private static func cleanBullet(_ text: String) -> String {
        if text.hasPrefix("- ") || text.hasPrefix("* ") {
            return String(text.dropFirst(2))
        }
        return text.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
    }

    private static func parseFileResult(_ text: String) -> (action: String, path: String)? {
        let cleaned = cleanBullet(text.trimmingCharacters(in: .whitespaces))
        for pattern in ["已创建", "已修改"] {
            let prefix = "\(pattern)："
            if cleaned.hasPrefix(prefix) {
                let path = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard path.hasPrefix("/") else { return nil }
                return (pattern, path)
            }
        }
        return nil
    }
}

private struct FileResultRow: View {
    let action: String
    let path: String
    let tint: Color

    private var fileName: String { URL(fileURLWithPath: path).lastPathComponent }

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(tint)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(action)：\(fileName)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(2)
                }

                Text("定位")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(tint.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help("在 Finder 中定位这个文件")
    }
}

/// 一键复制：整段内容进剪贴板，避免只能逐块选中。
struct CopyButton: View {
    let text: String
    var title: String = "复制"
    var helpText: String = "复制全部内容"
    @State private var copied = false

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                copied = false
            }
        } label: {
            Label(copied ? "已复制" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption2)
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.plain)
        .foregroundStyle(copied ? Color.green : Color.secondary)
        .help(helpText)
    }
}

private struct CodeBlockView: View {
    let content: String
    let language: String?

    private var displayedLanguage: String {
        let trimmed = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "代码片段" : trimmed
    }

    private var highlightedText: AttributedString {
        CodeSyntaxHighlighter.highlight(content, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(displayedLanguage, systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: content, title: "复制代码", helpText: "复制这段代码")
            }

            ScrollView(.horizontal) {
                Text(highlightedText)
                    .textSelection(.enabled)
                    .font(.system(size: 12, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }
}

private enum CodeSyntaxHighlighter {
    static func highlight(_ code: String, language: String?) -> AttributedString {
        let ns = NSMutableAttributedString(string: code)
        let fullRange = NSRange(location: 0, length: ns.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.12

        ns.addAttributes([
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ], range: fullRange)

        if inferredLanguage(language, code: code) == "xml" {
            applyXMLHighlights(to: ns, code: code)
        } else {
            applyGenericHighlights(to: ns, code: code, language: inferredLanguage(language, code: code))
        }

        return AttributedString(ns)
    }

    private static func inferredLanguage(_ language: String?, code: String) -> String {
        let trimmed = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if !trimmed.isEmpty { return trimmed }

        let sample = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if sample.hasPrefix("<?xml") || sample.hasPrefix("<") { return "xml" }
        if sample.contains("import SwiftUI") || sample.contains("let ") || sample.contains("var ") { return "swift" }
        if sample.contains("public class ") || sample.contains("System.out.println") { return "java" }
        if sample.contains("fun ") || sample.contains("val ") { return "kotlin" }
        if sample.contains("def ") || sample.contains("print(") { return "python" }
        if sample.hasPrefix("{") || sample.hasPrefix("[") { return "json" }
        return "plain"
    }

    private static func applyGenericHighlights(to text: NSMutableAttributedString, code: String, language: String) {
        let keywordSets: [String: [String]] = [
            "swift": ["import", "struct", "class", "enum", "protocol", "extension", "func", "let", "var", "if", "else", "guard", "return", "for", "in", "while", "switch", "case", "default", "private", "fileprivate", "internal", "public", "open", "static", "async", "await", "throw", "throws", "try", "nil", "true", "false"],
            "java": ["package", "import", "public", "private", "protected", "class", "interface", "enum", "static", "final", "void", "int", "long", "float", "double", "boolean", "char", "new", "return", "if", "else", "for", "while", "switch", "case", "break", "continue", "try", "catch", "throws", "throw", "null", "true", "false", "this"],
            "kotlin": ["package", "import", "class", "interface", "object", "data", "fun", "val", "var", "if", "else", "when", "for", "while", "return", "null", "true", "false", "private", "public", "internal", "protected", "override", "suspend", "try", "catch", "throw", "this"],
            "python": ["import", "from", "class", "def", "return", "if", "elif", "else", "for", "while", "in", "is", "not", "and", "or", "None", "True", "False", "try", "except", "finally", "with", "as", "pass", "break", "continue"],
            "json": [],
            "plain": []
        ]

        let keywords = keywordSets[language] ?? []
        if !keywords.isEmpty {
            let pattern = "\\b(" + keywords.joined(separator: "|") + ")\\b"
            apply(pattern: pattern, in: code, to: text, color: .systemPurple)
        }

        apply(pattern: #"(?<!\w)[A-Z][A-Za-z0-9_]*"#, in: code, to: text, color: .systemTeal)
        apply(pattern: #"\b\d+(\.\d+)?\b"#, in: code, to: text, color: .systemOrange)
        apply(pattern: #""(?:\\.|[^"\\])*""#, in: code, to: text, color: .systemRed)
        apply(pattern: #"'(?:\\.|[^'\\])*'"#, in: code, to: text, color: .systemRed)
        apply(pattern: #"@[A-Za-z_][A-Za-z0-9_]*"#, in: code, to: text, color: .systemBlue)

        switch language {
        case "python":
            apply(pattern: #"(?m)#.*$"#, in: code, to: text, color: .systemGreen)
        default:
            apply(pattern: #"(?m)//.*$"#, in: code, to: text, color: .systemGreen)
            apply(pattern: #"/\*[\s\S]*?\*/"#, in: code, to: text, color: .systemGreen)
        }
    }

    private static func applyXMLHighlights(to text: NSMutableAttributedString, code: String) {
        apply(pattern: #"<!--[\s\S]*?-->"#, in: code, to: text, color: .systemGreen)
        apply(pattern: #"</?[A-Za-z_:][A-Za-z0-9_.:-]*"#, in: code, to: text, color: .systemBlue)
        apply(pattern: #"\s[A-Za-z_:][A-Za-z0-9_.:-]*(?=\=)"#, in: code, to: text, color: .systemPurple)
        apply(pattern: #""[^"]*""#, in: code, to: text, color: .systemRed)
    }

    private static func apply(pattern: String, in code: String, to text: NSMutableAttributedString, color: NSColor) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        for match in regex.matches(in: code, options: [], range: range) {
            text.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }
}

private struct ResultBlock: Identifiable {
    enum Kind {
        case text(String)
        case code(String, language: String?)
    }

    let id = UUID()
    let kind: Kind

    static func parse(_ text: String) -> [ResultBlock] {
        let parts = text.components(separatedBy: "```")
        guard parts.count > 1 else {
            return [.init(kind: .text(text.trimmingCharacters(in: .whitespacesAndNewlines)))]
        }

        var blocks: [ResultBlock] = []
        for (index, part) in parts.enumerated() {
            if index.isMultiple(of: 2) {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    blocks.append(.init(kind: .text(trimmed)))
                }
            } else {
                let lines = part.components(separatedBy: "\n")
                let language = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines)
                let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { continue }
                // 模型经常把整段 Markdown 回答包进代码围栏（语言标签有时还是 kotlin 之类），
                // 若围栏内容本身看起来就是 Markdown 文档，就按 Markdown 渲染，否则才当代码块。
                // 复制走的始终是原始 text，不受这里影响。
                if isMarkdownFence(language: language, body: body) {
                    blocks.append(.init(kind: .text(body)))
                } else {
                    blocks.append(.init(kind: .code(body, language: language)))
                }
            }
        }
        return blocks.isEmpty ? [.init(kind: .text(text))] : blocks
    }

    /// 围栏内容是否应按 Markdown 渲染。
    private static func isMarkdownFence(language: String?, body: String) -> Bool {
        let lang = language?.lowercased() ?? ""
        if ["markdown", "md", "mdown", "mkd"].contains(lang) { return true }
        return looksLikeMarkdown(body)
    }

    /// 粗略判断一段文本是否像 Markdown 文档。
    /// 只采信真正代码里几乎不会出现的信号（表格 / 加粗 / 链接 / 二级及以上标题 / 标题+列表），
    /// 避免把 Python 的 `# 注释` 误判成 Markdown。
    private static func looksLikeMarkdown(_ body: String) -> Bool {
        var topHeadings = 0
        var deepHeadings = 0
        var hasBold = false
        var hasTable = false
        var hasLink = false
        var hasBulletList = false

        for rawLine in body.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.range(of: #"^#{2,6}\s+\S"#, options: .regularExpression) != nil { deepHeadings += 1 }
            else if line.range(of: #"^#\s+\S"#, options: .regularExpression) != nil { topHeadings += 1 }
            if line.range(of: #"\*\*[^*\s][^*]*\*\*"#, options: .regularExpression) != nil { hasBold = true }
            if line.hasPrefix("|"), line.hasSuffix("|"), line.contains("-") { hasTable = true }
            if line.range(of: #"\[[^\]\s]+\]\([^)\s]+\)"#, options: .regularExpression) != nil { hasLink = true }
            if line.range(of: #"^\s*([-*+]|\d+\.)\s+\S"#, options: .regularExpression) != nil { hasBulletList = true }
        }

        if hasTable || hasBold || hasLink { return true }
        if deepHeadings >= 1 { return true }
        if topHeadings >= 1 && hasBulletList { return true }
        return false
    }
}

// MARK: - 工具调用卡片

struct ToolCard: View {
    let run: ToolRun
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if expanded { detail }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .onAppear {
            if run.tool == .readFile, run.summary.hasSuffix("SKILL.md") {
                expanded = true
            }
        }
    }

    private var header: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .foregroundStyle(.tertiary)

                Image(systemName: run.tool.symbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)

                Text(run.tool.displayName)
                    .font(.system(size: 12, weight: .semibold))

                Text(run.summary.isEmpty ? run.argumentsText : run.summary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if let change = run.change, change.addedLines > 0 || change.removedLines > 0 {
                    Text("+\(change.addedLines)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.green)
                    Text("-\(change.removedLines)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.red)
                }

                statusBadge
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var statusBadge: some View {
        HStack(spacing: 4) {
            if run.status == .running || run.status == .waitingApproval {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: run.status.symbolName)
            }
            Text(run.status.label)
                .font(.caption2)
        }
        .foregroundStyle(statusColor)
    }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let change = run.change {
                DiffView(change: change)
            }
            if !run.output.isEmpty {
                ScrollView {
                    Text(run.output)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 220)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
    }

    private var statusColor: Color {
        switch run.status {
        case .running: return .secondary
        case .waitingApproval: return .orange
        case .succeeded: return .green
        case .failed: return .red
        case .denied: return .orange
        }
    }

    private var borderColor: Color {
        switch run.status {
        case .waitingApproval: return .orange.opacity(0.45)
        case .failed: return .red.opacity(0.35)
        default: return Color.primary.opacity(0.10)
        }
    }
}

// MARK: - Diff

/// 行级差异视图：绿色新增、红色删除、灰色上下文。
struct DiffView: View {
    let change: FileChange

    var body: some View {
        let lines = change.diffLines
        let added = lines.filter { $0.kind == .inserted }.count
        let removed = lines.filter { $0.kind == .removed }.count

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(.secondary)
                Text(change.path)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                if change.isNewFile {
                    Text("新文件")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.green.opacity(0.16)))
                }
                Spacer(minLength: 8)
                Text("+\(added)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.green)
                Text("-\(removed)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.red)
            }

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        row(line)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .textSelection(.enabled)
        }
    }

    private func row(_ line: DiffLine) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(line.oldNumber.map(String.init) ?? "")
                .frame(width: 36, alignment: .trailing)
                .foregroundStyle(.tertiary)
            Text(line.newNumber.map(String.init) ?? "")
                .frame(width: 36, alignment: .trailing)
                .foregroundStyle(.tertiary)

            Text(marker(line.kind))
                .frame(width: 14)
                .foregroundStyle(markerColor(line.kind))

            Text(line.text.isEmpty ? " " : line.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.primary)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.vertical, 1)
        .padding(.horizontal, 6)
        .background(background(line.kind))
    }

    private func marker(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .inserted: return "+"
        case .removed: return "-"
        case .context: return " "
        }
    }

    private func markerColor(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .inserted: return .green
        case .removed: return .red
        case .context: return .secondary
        }
    }

    private func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .inserted: return .green.opacity(0.13)
        case .removed: return .red.opacity(0.13)
        case .context: return .clear
        }
    }
}

// MARK: - Markdown 主题

/// 与结果卡片正文（13pt）保持一致的紧凑 Markdown 主题。
private extension Theme {
    static let hawk = Theme()
        .text {
            FontSize(13)
            ForegroundColor(.primary)
        }
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(12)
            BackgroundColor(Color(nsColor: .controlBackgroundColor))
        }
        .link {
            ForegroundColor(.accentColor)
        }
}
