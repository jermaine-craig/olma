import AppKit
import SwiftUI

/// User-selectable app appearance. Drives `NSApp.appearance`, which every
/// window, the menu bar, and the floating recorder pill follow — so the
/// adaptive brand colours and `ThemePalette` resolve to the chosen theme.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// The SwiftUI colour scheme to force on the window tree (`nil` = follow
    /// the system). Keeps `@Environment(\.colorScheme)` — and therefore the
    /// scheme-driven `ThemePalette` — in step with the dynamic brand colours.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The AppKit appearance to apply. `nil` follows the system setting.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// Apply app-wide. Safe to call on launch and whenever the setting changes.
    func apply() {
        NSApp.appearance = nsAppearance
    }
}
