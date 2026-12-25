import AppKit
import SwiftUI

/// 设置 → Skill：Trae「Manage」式单栏面板。
///
/// 顶部是搜索框 + 上传入口，下面是来源筛选 chips，主体是按来源展示的 Skill 列表：
/// 每行含图标、名称、来源徽标、描述与启用开关；点行可在弹窗里预览 SKILL.md 正文。
/// 停用的 Skill 仍保留在列表里（开关关闭、置灰），但不再注入给模型。
struct SkillsView: View {
    @Bindable var vm: AppViewModel
    /// 独立弹出时的返回回调；内嵌进设置左分类栏时为 nil。
    var onClose: (() -> Void)? = nil

    @State private var query = ""
    @State private var filter: SkillFilter = .all
    @State private var previewSkill: RegisteredSkill?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $previewSkill) { skill in
            SkillPreviewSheet(vm: vm, skill: skill, onClose: { previewSkill = nil })
                .frame(minWidth: 560, minHeight: 520)
        }
    }

    // MARK: - 顶部：标题 + 搜索 + 上传 + 更多操作 + 筛选

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help("返回设置")
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Skill")
                        .font(.system(size: 20, weight: .bold))
                    Text("管理已加载的 Skill：搜索、筛选、启用或停用、上传与引用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                searchField

                Button {
                    vm.uploadSkills()
                } label: {
                    Label("上传 Skill", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .help("把 Skill 文件夹或 SKILL.md 复制到技能库目录")

                moreMenu
            }

            chipsRow
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("搜索 Skill", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12))
        )
        .frame(width: 220)
    }

    private var moreMenu: some View {
        Menu {
            Button {
                vm.refreshSkills()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            Button {
                vm.revealSkillsLibrary()
            } label: {
                Label("定位技能库目录", systemImage: "folder")
            }
            Button {
                vm.chooseCustomSkill()
            } label: {
                Label("引用本地 Skill 文件夹", systemImage: "link")
            }
            Divider()
            Button {
                vm.uploadSkillsToWorkspace()
            } label: {
                Label("挂载到当前工作空间", systemImage: "shippingbox")
            }
            Menu("技能库位置") {
                Button {
                    vm.useDefaultSkillsLibrary()
                } label: {
                    Label("默认位置", systemImage: "internaldrive")
                }
                Button {
                    vm.useProjectSkillsLibrary()
                } label: {
                    Label("项目内", systemImage: "folder")
                }
                Button {
                    vm.chooseSkillsLibrary()
                } label: {
                    Label("选择目录…", systemImage: "folder.badge.gearshape")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
    }

    private var chipsRow: some View {
        HStack(spacing: 8) {
            ForEach(SkillFilter.allCases) { item in
                chip(item)
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ item: SkillFilter) -> some View {
        let selected = item == filter
        return Button {
            filter = item
        } label: {
            Text(item.title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(selected ? Color.primary.opacity(0.82) : Color.primary.opacity(0.06))
                )
                .foregroundStyle(selected ? Color(nsColor: .windowBackgroundColor) : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 主体

    @ViewBuilder
    private var content: some View {
        if vm.availableSkills.isEmpty {
            ContentUnavailableView(
                "当前没有发现 Skill",
                systemImage: "sparkles.rectangle.stack",
                description: Text(vm.isRefreshingSkills ? "正在扫描…"
                                                        : "点右上角「上传 Skill」，或把 Skill 放进技能库目录后刷新。")
            )
        } else if filteredSkills.isEmpty {
            ContentUnavailableView(
                "没有匹配的 Skill",
                systemImage: "magnifyingglass",
                description: Text("换个关键词，或切换上方的来源筛选。")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredSkills.enumerated()), id: \.element.id) { index, skill in
                        if index > 0 {
                            Divider().padding(.leading, 56)
                        }
                        skillRow(skill)
                    }
                }
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                )
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
        }
    }

    private func skillRow(_ skill: RegisteredSkill) -> some View {
        let enabled = vm.isSkillEnabled(skill)
        let desc = skill.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 12) {
            skillGlyph(skill)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(skill.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    sourceBadge(skill.source)
                }
                Text(desc.isEmpty ? "无描述" : desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 12)

            Button {
                vm.revealSkill(skill)
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .help("在访达中显示")

            Toggle("", isOn: enabledBinding(skill))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(enabled ? "已启用，点击停用（停用后不再注入给模型）" : "已停用，点击启用")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { previewSkill = skill }
        .opacity(enabled ? 1 : 0.5)
        .help("点击查看 SKILL.md 正文")
    }

    private func skillGlyph(_ skill: RegisteredSkill) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.accentColor.opacity(0.12))
            .frame(width: 30, height: 30)
            .overlay(
                Image(systemName: glyphSymbol(for: skill.source))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            )
    }

    private func sourceBadge(_ source: String) -> some View {
        Text(source)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            .foregroundStyle(Color.accentColor)
    }

    private func glyphSymbol(for source: String) -> String {
        switch source {
        case "技能库": return "sparkles"
        case "项目": return "shippingbox"
        case "自定义": return "link"
        default: return "sparkles.rectangle.stack"
        }
    }

    private func enabledBinding(_ skill: RegisteredSkill) -> Binding<Bool> {
        Binding(
            get: { vm.isSkillEnabled(skill) },
            set: { vm.setSkillEnabled(skill, enabled: $0) }
        )
    }

    private var filteredSkills: [RegisteredSkill] {
        var result = vm.availableSkills
        switch filter {
        case .all: break
        case .library: result = result.filter { $0.source == "技能库" }
        case .project: result = result.filter { $0.source == "项目" }
        case .custom: result = result.filter { $0.source == "自定义" }
        }

        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return result }
        return result.filter {
            $0.name.lowercased().contains(keyword)
                || $0.summary.lowercased().contains(keyword)
                || $0.id.lowercased().contains(keyword)
        }
    }
}

// MARK: - 来源筛选

/// 顶部 chips 的分组，对应 Skill 的来源。
private enum SkillFilter: String, CaseIterable, Identifiable {
    case all
    case library
    case project
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .library: return "技能库"
        case .project: return "项目"
        case .custom: return "自定义"
        }
    }
}

// MARK: - 预览弹窗

/// 单个 Skill 的正文预览：展示来源与路径，可在此直接启停或定位目录。
private struct SkillPreviewSheet: View {
    @Bindable var vm: AppViewModel
    let skill: RegisteredSkill
    let onClose: () -> Void

    var body: some View {
        ModalSheet(title: skill.name, onClose: onClose) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(skill.source)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                            .foregroundStyle(Color.accentColor)
                        Text(skill.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }

                    Divider()

                    Text(skill.content)
                        .font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Toggle("启用此 Skill", isOn: Binding(
                        get: { vm.isSkillEnabled(skill) },
                        set: { vm.setSkillEnabled(skill, enabled: $0) }
                    ))
                    Spacer()
                    Button("在访达中显示") { vm.revealSkill(skill) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}
