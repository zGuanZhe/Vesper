import SwiftUI
import VesperCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case companion
    case journal
    case gateway
    case general
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .companion: return "桌面伴侣"
        case .journal: return "共同手账"
        case .gateway: return "AI 网关"
        case .general: return "快捷键"
        case .permissions: return "权限与体检"
        }
    }

    var systemImage: String {
        switch self {
        case .companion: return "sparkles"
        case .journal: return "book.closed"
        case .gateway: return "cpu"
        case .general: return "command"
        case .permissions: return "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var companion: CompanionPetController
    let affectiveEngine: AffectiveStateEngine
    @Bindable var voiceCoordinator: CompanionVoiceCoordinator
    @Bindable var musicRhythmService: MusicRhythmService
    let onAppearanceChange: (AppearanceMode) -> Void
    let onCompanionVisibilityChange: () -> Void
    let onPreviewWhisper: () -> Void

    @State private var selectedTab: SettingsTab = .companion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            tabHeaderBar

            Divider()
                .overlay(GlassTokens.softLilac.opacity(0.22))

            Group {
                switch selectedTab {
                case .companion:
                    CompanionSettingsTab(
                        settingsStore: settingsStore,
                        companion: companion,
                        affectiveEngine: affectiveEngine,
                        voiceCoordinator: voiceCoordinator,
                        musicRhythmService: musicRhythmService,
                        onCompanionVisibilityChange: onCompanionVisibilityChange,
                        onPreviewWhisper: onPreviewWhisper
                    )
                case .journal:
                    CompanionJournalView(settingsStore: settingsStore, affectiveEngine: affectiveEngine)
                case .gateway:
                    GatewaySettingsTab(settingsStore: settingsStore)
                case .general:
                    GeneralSettingsTab(
                        settingsStore: settingsStore,
                        onAppearanceChange: onAppearanceChange
                    )
                case .permissions:
                    PermissionsSettingsTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(GlassTokens.primaryPurple)
        .frame(width: 600, height: 540)
    }

    private var tabHeaderBar: some View {
        HStack(spacing: 8) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.12)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.white : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        isSelected
                            ? GlassTokens.primaryPurple.opacity(colorScheme == .dark ? 0.72 : 0.88)
                            : Color.clear,
                        in: Capsule()
                    )
                    .overlay {
                        if isSelected {
                            Capsule().strokeBorder(GlassTokens.softLilac.opacity(0.55), lineWidth: 0.6)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            colorScheme == .dark
                ? Color(red: 0.10, green: 0.08, blue: 0.16).opacity(0.65)
                : Color(red: 0.96, green: 0.94, blue: 1.0).opacity(0.85)
        )
    }
}

/// Shared slider control row reused across settings tabs.
struct SettingsSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 90, alignment: .leading)
            Slider(value: $value, in: range, step: step)
                .onChange(of: value) { _, newValue in
                    onChange(newValue)
                }
            Text(valueText)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(GlassTokens.primaryPurple)
                .frame(width: 44, alignment: .trailing)
        }
    }
}
