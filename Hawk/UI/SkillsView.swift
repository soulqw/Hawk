import SwiftUI

struct SkillsView: View {
    @Bindable var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: RegisteredSkill.ID?

    private var selectedSkill: RegisteredSkill? {
        guard let selection else { return vm.availableSkills.first }
        return vm.availableSkills.first(where: { $0.id == selection }) ?? vm.availableSkills.first
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            content
        }
        .onAppear {
            if selection == nil {
                selection = vm.availableSkills.first?.id
            }
        }
        .onChange(of: vm.availableSkills) { _, newValue in
            if selection == nil || !newValue.contains(where: { $0.id == selection }) {
                selection = newValue.first?.id
            }
        }
    }

    /// 顶部条：左侧标题，右侧「定位 Skill 目录」与关闭按钮。
    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("Skill")
                .font(.system(size: 13, weight: .semibold))

            Spacer(minLength: 8)

            Button {
                vm.refreshSkills()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .help("重新扫描技能目录")

            Button {
                if let skill = selectedSkill {
                    vm.revealSkill(skill)
                } else {
                    vm.revealSkillsLibrary()
                }
            } label: {
                Label("定位 Skill 目录", systemImage: "folder")
            }
            .controlSize(.small)
            .help("在访达中定位当前选中 Skill 所在目录")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭")
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var content: some View {
        NavigationSplitView {
            Group {
                if vm.availableSkills.isEmpty {
                    ContentUnavailableView(
                        "当前没有发现 Skill",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text(vm.isRefreshingSkills ? "正在扫描…" : "把 Skill 放进技能目录后点刷新。")
                    )
                } else {
                    List(selection: $selection) {
                        ForEach(vm.availableSkills) { skill in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(skill.name)
                                    .font(.body.weight(.medium))
                                Text(skill.source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                            .tag(skill.id)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            if let skill = selectedSkill {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(skill.name)
                            .font(.title3.weight(.semibold))

                        Text(skill.content)
                            .font(.system(size: 13, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView(
                    "请选择一个 Skill",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text("左侧列出当前已加载的 Skill。")
                )
            }
        }
    }
}
