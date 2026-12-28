#if DEBUG
import AppKit
import SwiftUI
import VesperCore

enum MockCardState: String, CaseIterable, Identifiable {
    case ready
    case ocrText
    case conversation
    case subSelection

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ready: return "待命"
        case .ocrText: return "截图长文"
        case .conversation: return "多轮+思考"
        case .subSelection: return "划词引用"
        }
    }
}

@MainActor
final class DebugGlassTunerController {
    private var window: NSWindow?
    private let tuning: GlassTuningConfig
    private let onSelectMock: (MockCardState) -> Void

    init(
        tuning: GlassTuningConfig = .shared,
        onSelectMock: @escaping (MockCardState) -> Void
    ) {
        self.tuning = tuning
        self.onSelectMock = onSelectMock
    }

    func toggle() {
        if let window, window.isVisible {
            window.orderOut(nil)
            return
        }
        if window == nil {
            let view = DebugGlassTunerView(tuning: tuning, onSelectMock: onSelectMock)
            let hosting = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: hosting)
            w.title = "Vesper 玻璃实时调参器（Debug）"
            w.styleMask = [.titled, .closable, .utilityWindow]
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.setFrameOrigin(NSPoint(x: 80, y: 180))
            self.window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct DebugGlassTunerView: View {
    @Bindable var tuning: GlassTuningConfig
    let onSelectMock: (MockCardState) -> Void

    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一键预设").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button("晶透清润") { tuning.applyPresetCrystalClear() }
                        Button("原生 Regular") { tuning.applyPresetNativeRegular() }
                        Button("Variant 15") { tuning.applyPresetAppleVariant15() }
                        Button("纯 Clear") { tuning.applyPresetPureClear() }
                    }
                    .controlSize(.small)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Mock 卡片预览（无需截屏或发请求）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(MockCardState.allCases) { state in
                            Button(state.label) { onSelectMock(state) }
                        }
                    }
                    .controlSize(.small)
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Picker("底层模式", selection: $tuning.backdropMode) {
                        ForEach(GlassBackdropMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tuning.backdropMode) { _, _ in tuning.notifyChanged() }

                    HStack {
                        Text("玻璃 Variant")
                            .font(.caption)
                            .frame(width: 120, alignment: .leading)
                        Stepper(
                            value: $tuning.glassVariant,
                            in: -1...19
                        ) {
                            Text(tuning.glassVariant < 0 ? "默认(.style)" : "Variant \(tuning.glassVariant)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .onChange(of: tuning.glassVariant) { _, _ in tuning.notifyChanged() }
                    }

                    if tuning.backdropMode == .clearOverMaterial {
                        Picker("底模糊材质", selection: $tuning.materialKind) {
                            ForEach(GlassMaterialKind.allCases) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .onChange(of: tuning.materialKind) { _, _ in tuning.notifyChanged() }

                        sliderRow("底模糊透明度", value: $tuning.materialAlpha, range: 0...1)
                    }

                    sliderRow("原生 tintColor", value: $tuning.tintAlpha, range: 0...0.8)
                    sliderRow("tint 灰度(0黑/1白)", value: $tuning.tintGray, range: 0...1)
                    sliderRow("暗/亮底遮罩", value: $tuning.scrimAlpha, range: 0...0.6)
                    sliderRow("内槽遮罩浓度", value: $tuning.wellAlpha, range: 0...0.5)
                    sliderRow("控件描边透明度", value: $tuning.controlBorderAlpha, range: 0...0.45)
                    sliderRow("外框圆角", value: $tuning.cornerRadius, range: 14...32, format: "%.0f")

                    Toggle("显示自定义外描边（易双层白边）", isOn: $tuning.showCustomRim)
                        .onChange(of: tuning.showCustomRim) { _, _ in tuning.notifyChanged() }
                    Toggle("内层按钮叠用 .glassEffect", isOn: $tuning.useInnerGlassButtons)
                        .onChange(of: tuning.useInnerGlassButtons) { _, _ in tuning.notifyChanged() }
                    Toggle("「翻译」使用彩色强调底", isOn: $tuning.prominentSolidFill)
                        .onChange(of: tuning.prominentSolidFill) { _, _ in tuning.notifyChanged() }
                    Toggle("交互式液态反馈 (macOS 27+)", isOn: $tuning.interactiveGlass)
                        .onChange(of: tuning.interactiveGlass) { _, _ in tuning.notifyChanged() }
                }

                Divider()

                HStack {
                    Button(copied ? "已复制参数" : "复制 Swift 参数") {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(tuning.exportSwiftSnippet(), forType: .string)
                        copied = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1200))
                            copied = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Text("⌥⇧D 开关").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(16)
        }
        .frame(width: 390, height: 520)
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String = "%.2f"
    ) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 120, alignment: .leading)
            Slider(value: value, in: range)
                .onChange(of: value.wrappedValue) { _, _ in tuning.notifyChanged() }
            Text(String(format: format, value.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }
}
#endif
