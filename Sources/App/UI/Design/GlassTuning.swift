import AppKit
import Observation
import SwiftUI

enum GlassBackdropMode: String, CaseIterable, Identifiable {
    case clearOverMaterial
    case regular
    case clear

    var id: String { rawValue }

    var label: String {
        switch self {
        case .clearOverMaterial: return "清透+底模糊"
        case .regular: return "原生 Regular"
        case .clear: return "纯 Clear"
        }
    }
}

enum GlassMaterialKind: String, CaseIterable, Identifiable {
    case hudWindow
    case popover
    case menu
    case sidebar
    case underWindowBackground
    case fullScreenUI

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hudWindow: return "hudWindow"
        case .popover: return "popover"
        case .menu: return "menu"
        case .sidebar: return "sidebar"
        case .underWindowBackground: return "underWindow"
        case .fullScreenUI: return "fullScreenUI"
        }
    }

    var nsMaterial: NSVisualEffectView.Material {
        switch self {
        case .hudWindow: return .hudWindow
        case .popover: return .popover
        case .menu: return .menu
        case .sidebar: return .sidebar
        case .underWindowBackground: return .underWindowBackground
        case .fullScreenUI: return .fullScreenUI
        }
    }
}

@Observable
@MainActor
final class GlassTuningConfig {
    static let shared = GlassTuningConfig()

    // Default: Apple native `.clear` Liquid Glass with calibrated smoked-amethyst tint & adaptive reading depth —
    // crisper & glossier than milky `.regular`, while keeping high contrast without raw `variant 15` bleed-through.
    var backdropMode: GlassBackdropMode = .clear
    /// Optional `NSGlassEffectView` internal `_variant` (`-1` = standard public `.style`, `0...19` = macOS Tahoe/27 variants).
    var glassVariant: Int = -1
    var materialKind: GlassMaterialKind = .hudWindow
    var materialAlpha: Double = 0.0
    var tintAlpha: Double = 0.0
    var tintGray: Double = 0.10
    var scrimAlpha: Double = 0.08
    var wellAlpha: Double = 0.13
    var cornerRadius: Double = 24
    var showCustomRim: Bool = false
    var useInnerGlassButtons: Bool = false
    var prominentSolidFill: Bool = false
    var interactiveGlass: Bool = false
    var controlBorderAlpha: Double = 0.13

    var onChange: (() -> Void)?

    func notifyChanged() {
        onChange?()
    }

    func applyPresetCrystalClear() {
        backdropMode = .clear
        glassVariant = -1
        materialKind = .hudWindow
        materialAlpha = 0.0
        tintAlpha = 0.0
        tintGray = 0.10
        scrimAlpha = 0.08
        wellAlpha = 0.13
        cornerRadius = 24
        showCustomRim = false
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = false
        controlBorderAlpha = 0.13
        notifyChanged()
    }

    func applyPresetAppleVariant15() {
        backdropMode = .regular
        glassVariant = 15
        materialKind = .hudWindow
        materialAlpha = 0.0
        tintAlpha = 0.0
        tintGray = 0.12
        scrimAlpha = 0.0
        wellAlpha = 0.15
        cornerRadius = 24
        showCustomRim = false
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.12
        notifyChanged()
    }

    func applyPresetSpotlightDark() {
        backdropMode = .clearOverMaterial
        glassVariant = -1
        materialKind = .hudWindow
        materialAlpha = 0.62
        tintAlpha = 0.0
        tintGray = 0.08
        scrimAlpha = 0.16
        wellAlpha = 0.22
        cornerRadius = 24
        showCustomRim = false
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.16
        notifyChanged()
    }

    func applyPresetUltraClear() {
        backdropMode = .clearOverMaterial
        glassVariant = -1
        materialKind = .underWindowBackground
        materialAlpha = 0.34
        tintAlpha = 0.0
        tintGray = 0.05
        scrimAlpha = 0.22
        wellAlpha = 0.26
        cornerRadius = 26
        showCustomRim = true
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.20
        notifyChanged()
    }

    func applyPresetNativeRegular() {
        backdropMode = .regular
        glassVariant = -1
        materialKind = .hudWindow
        materialAlpha = 0.0
        tintAlpha = 0.0
        tintGray = 0.08
        scrimAlpha = 0.10
        wellAlpha = 0.18
        cornerRadius = 24
        showCustomRim = false
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.14
        notifyChanged()
    }

    func applyPresetPureClear() {
        backdropMode = .clear
        glassVariant = -1
        materialKind = .hudWindow
        materialAlpha = 0.0
        tintAlpha = 0.0
        tintGray = 0.08
        scrimAlpha = 0.12
        wellAlpha = 0.20
        cornerRadius = 26
        showCustomRim = false
        useInnerGlassButtons = true
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.16
        notifyChanged()
    }

    func exportSwiftSnippet() -> String {
        """
        backdropMode = .\(backdropMode.rawValue)
        glassVariant = \(glassVariant)
        materialKind = .\(materialKind.rawValue)
        materialAlpha = \(String(format: "%.2f", materialAlpha))
        tintAlpha = \(String(format: "%.2f", tintAlpha))
        tintGray = \(String(format: "%.2f", tintGray))
        scrimAlpha = \(String(format: "%.2f", scrimAlpha))
        wellAlpha = \(String(format: "%.2f", wellAlpha))
        cornerRadius = \(String(format: "%.0f", cornerRadius))
        showCustomRim = \(showCustomRim)
        useInnerGlassButtons = \(useInnerGlassButtons)
        prominentSolidFill = \(prominentSolidFill)
        interactiveGlass = \(interactiveGlass)
        controlBorderAlpha = \(String(format: "%.2f", controlBorderAlpha))
        """
    }
}
