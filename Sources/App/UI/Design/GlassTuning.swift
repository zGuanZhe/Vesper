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

    // Default tuned toward Apple Spotlight's smoked clear Liquid Glass (no double rim, no flat sticker fill).
    var backdropMode: GlassBackdropMode = .clearOverMaterial
    var materialKind: GlassMaterialKind = .hudWindow
    var materialAlpha: Double = 0.62
    var tintAlpha: Double = 0.0
    var tintGray: Double = 0.08
    var scrimAlpha: Double = 0.16
    var wellAlpha: Double = 0.22
    var cornerRadius: Double = 26
    var showCustomRim: Bool = false
    var useInnerGlassButtons: Bool = false
    var prominentSolidFill: Bool = false
    var interactiveGlass: Bool = true
    var controlBorderAlpha: Double = 0.16

    var onChange: (() -> Void)?

    func notifyChanged() {
        onChange?()
    }

    func applyPresetSpotlightDark() {
        backdropMode = .clearOverMaterial
        materialKind = .hudWindow
        materialAlpha = 0.62
        tintAlpha = 0.0
        tintGray = 0.08
        scrimAlpha = 0.16
        wellAlpha = 0.22
        cornerRadius = 26
        showCustomRim = false
        useInnerGlassButtons = false
        prominentSolidFill = false
        interactiveGlass = true
        controlBorderAlpha = 0.16
        notifyChanged()
    }

    func applyPresetUltraClear() {
        backdropMode = .clearOverMaterial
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
