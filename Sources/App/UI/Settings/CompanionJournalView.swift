import AppKit
import SwiftUI
import VesperCore

/// Transparent, user-controllable Phase D Companion Journal & Memory view backed directly by
/// `SparkBubble/agy-soul`'s single-writer `memory-cli.mjs` plus one-click Obsidian diary export.
struct CompanionJournalView: View {
    @Bindable var settingsStore: SettingsStore
    let affectiveEngine: AffectiveStateEngine

    @State private var bundle: AgySoulBridge.MemoryBundle?
    @State private var newJournalText: String = ""
    @State private var newJournalTags: String = "日常"
    @State private var sharedDraft: String = ""
    @State private var coreDraft: String = ""
    @State private var showFactsEditor: Bool = false
    @State private var statusBanner: String?
    @State private var isBusy: Bool = false

    var body: some View {
        Form {
            Section("今日心境与纪念卡") {
                let affect = affectiveEngine.snapshot()
                HStack(spacing: 14) {
                    metricChip("愉悦", pct: Int(round(((affect.valence + 1.0) * 0.5) * 100)))
                    metricChip("活力", pct: Int(round(affect.energy * 100)))
                    metricChip("亲近", pct: Int(round(affect.warmth * 100)))
                    Spacer()
                    Button("导出今日纪念卡到 Obsidian") {
                        exportTodayDiaryCard()
                    }
                    .controlSize(.small)
                }

                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(GlassTokens.primaryPurple)
                }
            }

            Section("记一笔陪伴手账（写入统一 agy-soul）") {
                TextField("写下今天值得记住的小事、偏好或约定…", text: $newJournalText)
                    .textFieldStyle(.roundedBorder)

                HStack(spacing: 8) {
                    TextField("标签（逗号分隔）", text: $newJournalTags)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 180)
                    Spacer()
                    Button("刷新") {
                        reloadBundle()
                    }
                    .controlSize(.small)
                    .disabled(isBusy)

                    Button("写入手账") {
                        addNewEntry()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isBusy || newJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("近期陪伴手账（可置顶 / 删除，完全透明）") {
                if let bundle, !bundle.entries.isEmpty {
                    ForEach(bundle.entries) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if entry.pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(GlassTokens.primaryPurple)
                                    }
                                    Text(entry.date.isEmpty ? "手账" : entry.date)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                    ForEach(entry.tags, id: \.self) { tag in
                                        Text("#\(tag)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(GlassTokens.primaryPurple)
                                    }
                                }
                                Text(entry.content)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 6)
                            Button {
                                togglePin(entry)
                            } label: {
                                Image(systemName: entry.pinned ? "pin.slash" : "pin")
                                    .font(.system(size: 11))
                                    .foregroundStyle(GlassTokens.primaryPurple)
                            }
                            .buttonStyle(.plain)
                            .help(entry.pinned ? "取消置顶" : "置顶记忆")

                            Button {
                                deleteEntry(entry)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(GlassTokens.dangerRed)
                            }
                            .buttonStyle(.plain)
                            .help("删除此条记忆")
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    Text("还没有手账条目喔——可以在上面随手记一条，或日常聊天后自动克制沉淀。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("共享事实与彼此印象（直接编辑修正）") {
                DisclosureGroup("展开编辑 shared / core 记忆原文", isExpanded: $showFactsEditor) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("共享事实（跨角色通用）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $sharedDraft)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(height: 76)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(GlassTokens.primaryPurple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                        Text("彼此印象与默契（Hiyori × 观）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $coreDraft)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(height: 76)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(GlassTokens.primaryPurple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                        HStack {
                            if let path = bundle?.journalFilePath {
                                Button("在 Finder 中定位") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                }
                                .controlSize(.small)
                            }
                            Spacer()
                            Button("保存记忆修改") {
                                saveFactsAndCore()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(isBusy)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            reloadBundle()
        }
    }

    private func metricChip(_ label: String, pct: Int) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(pct)%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(GlassTokens.primaryPurple)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(GlassTokens.primaryPurple.opacity(0.11), in: Capsule())
    }

    private func reloadBundle() {
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let loaded = AgySoulBridge.loadMemoryBundle()
            await MainActor.run {
                self.bundle = loaded
                self.sharedDraft = loaded?.sharedFacts ?? ""
                self.coreDraft = loaded?.coreImpressions ?? ""
                self.isBusy = false
            }
        }
    }

    private func addNewEntry() {
        let text = newJournalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let tags = newJournalTags
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let ok = AgySoulBridge.addJournalEntry(content: text, tags: tags.isEmpty ? ["vesper"] : tags)
            await MainActor.run {
                self.isBusy = false
                if ok {
                    self.newJournalText = ""
                    self.statusBanner = "已同步写入 agy-soul 陪伴手账。"
                    self.reloadBundle()
                } else {
                    self.statusBanner = "写入失败，请确认 ~/.gemini/config/agy-soul 已就绪。"
                }
            }
        }
    }

    private func togglePin(_ entry: AgySoulBridge.JournalEntry) {
        isBusy = true
        Task.detached(priority: .userInitiated) {
            _ = AgySoulBridge.togglePinJournalEntry(id: entry.id, unpin: entry.pinned)
            await MainActor.run {
                self.reloadBundle()
            }
        }
    }

    private func deleteEntry(_ entry: AgySoulBridge.JournalEntry) {
        isBusy = true
        Task.detached(priority: .userInitiated) {
            _ = AgySoulBridge.deleteJournalEntry(id: entry.id)
            await MainActor.run {
                self.statusBanner = "已删除该条手账记忆。"
                self.reloadBundle()
            }
        }
    }

    private func saveFactsAndCore() {
        let s = sharedDraft
        let c = coreDraft
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let ok1 = AgySoulBridge.saveSharedFacts(s)
            let ok2 = AgySoulBridge.saveCoreImpressions(c)
            await MainActor.run {
                self.isBusy = false
                self.statusBanner = (ok1 && ok2) ? "已保存共享事实与核心印象。" : "保存部分失败，请检查 agy-soul 权限。"
                self.reloadBundle()
            }
        }
    }

    private func exportTodayDiaryCard() {
        let snap = AgySoulBridge.loadSnapshot()
        let affect = affectiveEngine.snapshot()
        do {
            let url = try ObsidianArchiver.archiveCompanionDiaryCard(
                characterName: snap?.characterName ?? "Hiyori",
                userName: snap?.userName ?? "观",
                affect: affect,
                entries: bundle?.entries ?? [],
                sharedFacts: bundle?.sharedFacts ?? "",
                coreImpressions: bundle?.coreImpressions ?? "",
                directoryPath: settingsStore.settings.obsidianArchiveDirectory
            )
            statusBanner = "已归档今日纪念卡：\(url.lastPathComponent)"
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }
}
