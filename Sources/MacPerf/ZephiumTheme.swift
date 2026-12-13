import SwiftUI
import AppKit

/// Authentic light & dark color presets extracted from zephium-browser/Zephium (theme-presets.json).
enum ZephiumPreset: String, CaseIterable, Identifiable {
    case zephium = "Zephium"
    case midnight = "Midnight"
    case paper = "Paper"
    case tokyoNight = "Tokyo Night"
    case rosePine = "Rosé Pine"
    case nord = "Nord"

    var id: String { rawValue }

    func bg(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0x1A1A1D)
            case .midnight:   return Color(hex: 0x0F1322)
            case .paper:      return Color(hex: 0x1C1B19)
            case .tokyoNight: return Color(hex: 0x1A1B26)
            case .rosePine:   return Color(hex: 0x191724)
            case .nord:       return Color(hex: 0x2E3440)
            }
        } else {
            switch self {
            case .zephium:    return Color(hex: 0xF1F3F7)
            case .midnight:   return Color(hex: 0xEEF1F7)
            case .paper:      return Color(hex: 0xF6F4EF)
            case .tokyoNight: return Color(hex: 0xE6E9F2)
            case .rosePine:   return Color(hex: 0xFAF4ED)
            case .nord:       return Color(hex: 0xECEFF4)
            }
        }
    }

    func ground(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0x1F1F22)
            case .midnight:   return Color(hex: 0x141827)
            case .paper:      return Color(hex: 0x21201E)
            case .tokyoNight: return Color(hex: 0x1E1F2B)
            case .rosePine:   return Color(hex: 0x1E1C29)
            case .nord:       return Color(hex: 0x333945)
            }
        } else {
            switch self {
            case .zephium:    return Color(hex: 0xF7F9FC)
            case .midnight:   return Color(hex: 0xF4F7FC)
            case .paper:      return Color(hex: 0xFAF8F4)
            case .tokyoNight: return Color(hex: 0xF2F4FA)
            case .rosePine:   return Color(hex: 0xFCF8F3)
            case .nord:       return Color(hex: 0xF5F7FA)
            }
        }
    }

    func cardSurface(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0x121215)
            case .midnight:   return Color(hex: 0x0A0E1B)
            case .paper:      return Color(hex: 0x151412)
            case .tokyoNight: return Color(hex: 0x131520)
            case .rosePine:   return Color(hex: 0x13111E)
            case .nord:       return Color(hex: 0x242933)
            }
        } else {
            return Color.white
        }
    }

    func fg(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0xF4F4F6)
            case .midnight:   return Color(hex: 0xE5E9F4)
            case .paper:      return Color(hex: 0xEEEBE4)
            case .tokyoNight: return Color(hex: 0xC0CAF5)
            case .rosePine:   return Color(hex: 0xE0DEF4)
            case .nord:       return Color(hex: 0xECEFF4)
            }
        } else {
            switch self {
            case .zephium:    return Color(hex: 0x181B22)
            case .midnight:   return Color(hex: 0x141A2C)
            case .paper:      return Color(hex: 0x23211D)
            case .tokyoNight: return Color(hex: 0x262D47)
            case .rosePine:   return Color(hex: 0x3F3A56)
            case .nord:       return Color(hex: 0x2E3440)
            }
        }
    }

    func accent(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0x7EA3FF)
            case .midnight:   return Color(hex: 0x7EA3FF)
            case .paper:      return Color(hex: 0x8FA8F2)
            case .tokyoNight: return Color(hex: 0x7AA2F7)
            case .rosePine:   return Color(hex: 0xEBBCBA)
            case .nord:       return Color(hex: 0x88C0D0)
            }
        } else {
            switch self {
            case .zephium:    return Color(hex: 0x2563EB)
            case .midnight:   return Color(hex: 0x3460DE)
            case .paper:      return Color(hex: 0x3A62D9)
            case .tokyoNight: return Color(hex: 0x2E7DE9)
            case .rosePine:   return Color(hex: 0xC86B68)
            case .nord:       return Color(hex: 0x4C729C)
            }
        }
    }

    func skyGlow(dark: Bool) -> Color {
        if dark {
            switch self {
            case .zephium:    return Color(hex: 0x3A3D4A)
            case .midnight:   return Color(hex: 0x2B4C8C)
            case .paper:      return Color(hex: 0x4A443B)
            case .tokyoNight: return Color(hex: 0x33467C)
            case .rosePine:   return Color(hex: 0x4A3554)
            case .nord:       return Color(hex: 0x4C6B8A)
            }
        } else {
            switch self {
            case .zephium:    return Color(hex: 0x60A5FA)
            case .midnight:   return Color(hex: 0x3B82F6)
            case .paper:      return Color(hex: 0x93C5FD)
            case .tokyoNight: return Color(hex: 0x60A5FA)
            case .rosePine:   return Color(hex: 0xF0ABBC)
            case .nord:       return Color(hex: 0x7DD3FC)
            }
        }
    }
}

@MainActor
final class ThemeStore: ObservableObject {
    @Published var preset: ZephiumPreset {
        didSet {
            UserDefaults.standard.set(preset.rawValue, forKey: "macperf.zephium.preset")
        }
    }

    @Published var isDarkMode: Bool {
        didSet {
            UserDefaults.standard.set(isDarkMode, forKey: "macperf.zephium.isDark")
        }
    }

    var bg: Color { preset.bg(dark: isDarkMode) }
    var ground: Color { preset.ground(dark: isDarkMode) }
    var cardSurface: Color { preset.cardSurface(dark: isDarkMode) }
    var fg: Color { preset.fg(dark: isDarkMode) }
    var accent: Color { preset.accent(dark: isDarkMode) }
    var skyGlow: Color { preset.skyGlow(dark: isDarkMode) }

    var borderColor: Color {
        isDarkMode ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var subtleFill: Color {
        isDarkMode ? Color.white.opacity(0.08) : Color.white.opacity(0.60)
    }

    var selectedPillFill: Color {
        isDarkMode ? Color.white.opacity(0.16) : Color.white.opacity(0.84)
    }

    var hoverPillFill: Color {
        isDarkMode ? Color.white.opacity(0.08) : Color.white.opacity(0.45)
    }

    init() {
        if let saved = UserDefaults.standard.string(forKey: "macperf.zephium.preset"),
           let parsed = ZephiumPreset(rawValue: saved) {
            self.preset = parsed
        } else {
            self.preset = .zephium
        }

        if UserDefaults.standard.object(forKey: "macperf.zephium.isDark") != nil {
            self.isDarkMode = UserDefaults.standard.bool(forKey: "macperf.zephium.isDark")
        } else {
            self.isDarkMode = false // Zephium Light Mode default
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

/// Custom NSVisualEffectView that configures clean hidden-titlebar chrome while keeping the NSWindow OPAQUE
/// (setting window.isOpaque = false on a large window forces WindowServer into 100% GPU full-window alpha compositing!).
final class GlassEffectNSView: NSVisualEffectView {
    var configureMainWindow: Bool = true

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard configureMainWindow, let window, !(window is NSPanel) else { return }
        window.isOpaque = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
    }
}

/// Native macOS translucent vibrancy backdrop (Arc / Zephium frosted glass).
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var isDark: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = GlassEffectNSView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true
        view.appearance = NSAppearance(named: isDark ? .vibrantDark : .vibrantLight)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
        nsView.appearance = NSAppearance(named: isDark ? .vibrantDark : .vibrantLight)
    }
}
