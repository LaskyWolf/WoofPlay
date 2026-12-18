import SwiftUI

/// The same presets and families as Woof Music's SettingsStore.
struct AccentPreset: Identifiable, Hashable {
    let name: String
    let color: Color
    var id: String { name }

    /// The icons in "App Icons" are named after the accent. The main icon is Default Blue.
    var alternateIconName: String? {
        name == AccentPreset.all[0].name ? nil : name
    }

    static let all: [AccentPreset] = [
        AccentPreset(name: "Default Blue", color: Color(red: 0, green: 0.48, blue: 1)),
        AccentPreset(name: "Sky", color: Color(red: 0.08, green: 0.62, blue: 0.94)),
        AccentPreset(name: "Cyan", color: Color(red: 0.15, green: 0.70, blue: 0.90)),
        AccentPreset(name: "Turquoise", color: Color(red: 0.03, green: 0.57, blue: 0.70)),
        AccentPreset(name: "Cobalt", color: Color(red: 0.12, green: 0.34, blue: 0.88)),
        AccentPreset(name: "Navy", color: Color(red: 0.14, green: 0.25, blue: 0.62)),
        AccentPreset(name: "Indigo", color: Color(red: 0.33, green: 0.40, blue: 0.95)),
        AccentPreset(name: "Lavender", color: Color(red: 0.55, green: 0.47, blue: 0.94)),
        AccentPreset(name: "Violet", color: Color(red: 0.48, green: 0.22, blue: 0.92)),
        AccentPreset(name: "Purple", color: Color(red: 0.60, green: 0.35, blue: 0.90)),
        AccentPreset(name: "Magenta", color: Color(red: 0.78, green: 0.18, blue: 0.85)),
        AccentPreset(name: "Sakura", color: Color(red: 0.93, green: 0.29, blue: 0.60)),
        AccentPreset(name: "Pink", color: Color(red: 0.94, green: 0.35, blue: 0.66)),
        AccentPreset(name: "Rose", color: Color(red: 0.98, green: 0.18, blue: 0.28)),
        AccentPreset(name: "Red", color: Color(red: 0.91, green: 0.22, blue: 0.22)),
        AccentPreset(name: "Crimson", color: Color(red: 0.73, green: 0.11, blue: 0.11)),
        AccentPreset(name: "Coral", color: Color(red: 0.96, green: 0.36, blue: 0.30)),
        AccentPreset(name: "Orange", color: Color(red: 0.95, green: 0.45, blue: 0.13)),
        AccentPreset(name: "Peach", color: Color(red: 0.98, green: 0.56, blue: 0.22)),
        AccentPreset(name: "Amber", color: Color(red: 0.98, green: 0.70, blue: 0.15)),
        AccentPreset(name: "Gold", color: Color(red: 0.85, green: 0.61, blue: 0.04)),
        AccentPreset(name: "Lime", color: Color(red: 0.55, green: 0.75, blue: 0.20)),
        AccentPreset(name: "Green", color: Color(red: 0.18, green: 0.72, blue: 0.32)),
        AccentPreset(name: "Emerald", color: Color(red: 0.03, green: 0.63, blue: 0.43)),
        AccentPreset(name: "Mint", color: Color(red: 0.11, green: 0.73, blue: 0.66)),
        AccentPreset(name: "Teal", color: Color(red: 0.12, green: 0.65, blue: 0.60)),
        AccentPreset(name: "Brown", color: Color(red: 0.62, green: 0.43, blue: 0.30)),
        AccentPreset(name: "Slate", color: Color(red: 0.38, green: 0.45, blue: 0.55)),
        AccentPreset(name: "Seafoam", color: Color(red: 0x8F / 255.0, green: 0xDC / 255.0, blue: 0xCB / 255.0)),
        AccentPreset(name: "Lagoon", color: Color(red: 0x0E / 255.0, green: 0x7C / 255.0, blue: 0x7B / 255.0)),
        AccentPreset(name: "Aqua", color: Color(red: 0x5F / 255.0, green: 0xD3 / 255.0, blue: 0xF0 / 255.0)),
        AccentPreset(name: "Ice", color: Color(red: 0xA5 / 255.0, green: 0xE4 / 255.0, blue: 0xF5 / 255.0)),
        AccentPreset(name: "Ocean", color: Color(red: 0x0B / 255.0, green: 0x6E / 255.0, blue: 0x8F / 255.0)),
        AccentPreset(name: "Denim", color: Color(red: 0x4A / 255.0, green: 0x6F / 255.0, blue: 0xA5 / 255.0)),
        AccentPreset(name: "Periwinkle", color: Color(red: 0xA3 / 255.0, green: 0xA8 / 255.0, blue: 0xF5 / 255.0)),
        AccentPreset(name: "Iris", color: Color(red: 0x6E / 255.0, green: 0x4F / 255.0, blue: 0xD6 / 255.0)),
        AccentPreset(name: "Midnight", color: Color(red: 0x2E / 255.0, green: 0x2A / 255.0, blue: 0x7A / 255.0)),
        AccentPreset(name: "Orchid", color: Color(red: 0xD5 / 255.0, green: 0x8B / 255.0, blue: 0xE8 / 255.0)),
        AccentPreset(name: "Plum", color: Color(red: 0x6B / 255.0, green: 0x2A / 255.0, blue: 0x7A / 255.0)),
        AccentPreset(name: "Bubblegum", color: Color(red: 0xFF / 255.0, green: 0x8A / 255.0, blue: 0xC4 / 255.0)),
        AccentPreset(name: "Blush", color: Color(red: 0xF7 / 255.0, green: 0xB2 / 255.0, blue: 0xC9 / 255.0)),
        AccentPreset(name: "Cherry", color: Color(red: 0xD1 / 255.0, green: 0x18 / 255.0, blue: 0x3F / 255.0)),
        AccentPreset(name: "Ruby", color: Color(red: 0x9B / 255.0, green: 0x1B / 255.0, blue: 0x30 / 255.0)),
        AccentPreset(name: "Tangerine", color: Color(red: 0xFF / 255.0, green: 0x6A / 255.0, blue: 0x00 / 255.0)),
        AccentPreset(name: "Apricot", color: Color(red: 0xFF / 255.0, green: 0xB2 / 255.0, blue: 0x7A / 255.0)),
        AccentPreset(name: "Rust", color: Color(red: 0xB5 / 255.0, green: 0x50 / 255.0, blue: 0x1E / 255.0)),
        AccentPreset(name: "Lemon", color: Color(red: 0xF5 / 255.0, green: 0xD9 / 255.0, blue: 0x0A / 255.0)),
        AccentPreset(name: "Honey", color: Color(red: 0xE8 / 255.0, green: 0xA3 / 255.0, blue: 0x3D / 255.0)),
        AccentPreset(name: "Mustard", color: Color(red: 0xB8 / 255.0, green: 0x90 / 255.0, blue: 0x0F / 255.0)),
        AccentPreset(name: "Forest", color: Color(red: 0x1E / 255.0, green: 0x6B / 255.0, blue: 0x3A / 255.0)),
        AccentPreset(name: "Sage", color: Color(red: 0x8F / 255.0, green: 0xB3 / 255.0, blue: 0x9A / 255.0)),
        AccentPreset(name: "Caramel", color: Color(red: 0xC6 / 255.0, green: 0x8A / 255.0, blue: 0x4A / 255.0)),
        AccentPreset(name: "Mocha", color: Color(red: 0x6F / 255.0, green: 0x4E / 255.0, blue: 0x37 / 255.0)),
        AccentPreset(name: "Sand", color: Color(red: 0xC9 / 255.0, green: 0xAE / 255.0, blue: 0x87 / 255.0)),
        AccentPreset(name: "Chestnut", color: Color(red: 0x8B / 255.0, green: 0x3E / 255.0, blue: 0x2F / 255.0)),
        AccentPreset(name: "Graphite", color: Color(red: 0x4A / 255.0, green: 0x4A / 255.0, blue: 0x50 / 255.0)),
        AccentPreset(name: "Silver", color: Color(red: 0xA8 / 255.0, green: 0xAE / 255.0, blue: 0xB8 / 255.0)),
        AccentPreset(name: "Steel", color: Color(red: 0x5B / 255.0, green: 0x7A / 255.0, blue: 0x99 / 255.0)),
        AccentPreset(name: "Charcoal", color: Color(red: 0x2F / 255.0, green: 0x33 / 255.0, blue: 0x38 / 255.0))
    ]

    /// The accents by family, for the picker. Tapping a family picks its first accent.
    static let families: [[AccentPreset]] = [
        ["Mint", "Teal", "Seafoam", "Lagoon"],
        ["Cyan", "Turquoise", "Aqua", "Ice", "Ocean"],
        ["Default Blue", "Sky", "Cobalt", "Navy", "Denim"],
        ["Indigo", "Lavender", "Periwinkle", "Iris", "Midnight"],
        ["Purple", "Violet", "Magenta", "Orchid", "Plum"],
        ["Pink", "Sakura", "Rose", "Bubblegum", "Blush"],
        ["Red", "Crimson", "Coral", "Cherry", "Ruby"],
        ["Orange", "Peach", "Tangerine", "Apricot", "Rust"],
        ["Amber", "Gold", "Lemon", "Honey", "Mustard"],
        ["Green", "Lime", "Emerald", "Forest", "Sage"],
        ["Brown", "Caramel", "Mocha", "Sand", "Chestnut"],
        ["Slate", "Graphite", "Silver", "Steel", "Charcoal"]
    ].map { names in names.compactMap { name in all.first { $0.name == name } } }

    /// The family `name` belongs to, or the first family for an unknown name.
    static func family(of name: String) -> [AccentPreset] {
        families.first { family in family.contains { $0.name == name } } ?? families[0]
    }
}

extension Color {
    /// Black or white, whichever has more contrast on this colour (WCAG relative luminance).
    var readableInk: Color {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        // Contrast with white is 1.05 / (L + 0.05), with black (L + 0.05) / 0.05.
        return 1.05 / (luminance + 0.05) >= (luminance + 0.05) / 0.05 ? .white : .black
    }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Library's playlists, as rows or as covers in two columns, as in Woof Music.
enum LibraryLayout: String, CaseIterable, Identifiable {
    case list = "List", grid = "Grid"
    var id: Self { self }
    var symbol: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

final class AppSettings: ObservableObject {
    private static let accentKey = "settings.accentName"
    private static let themeKey = "settings.themeMode"
    private static let libraryLayoutKey = "settings.libraryLayout"
    private static let startTabKey = "settings.startTab"
    private static let leftHandedKey = "settings.leftHandedTabBar"

    @Published var accentName: String {
        didSet { UserDefaults.standard.set(accentName, forKey: Self.accentKey) }
    }
    @Published var themeMode: ThemeMode {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: Self.themeKey) }
    }

    @Published var libraryLayout: LibraryLayout {
        didSet { UserDefaults.standard.set(libraryLayout.rawValue, forKey: Self.libraryLayoutKey) }
    }
    @Published var startTab: AppTab {
        didSet { UserDefaults.standard.set(startTab.rawValue, forKey: Self.startTabKey) }
    }
    /// Search on the left of the tab bar, nearer a left thumb.
    @Published var leftHandedTabBar: Bool {
        didSet { UserDefaults.standard.set(leftHandedTabBar, forKey: Self.leftHandedKey) }
    }

    /// Read before the settings object exists, for the tab the app opens on.
    static var savedStartTab: AppTab {
        UserDefaults.standard.string(forKey: startTabKey).flatMap(AppTab.init(rawValue:)) ?? .home
    }

    var accentColor: Color { Self.color(named: accentName) }

    /// A name no preset has, as from an older version, falls back to Default Blue.
    static func color(named name: String) -> Color {
        AccentPreset.all.first { $0.name == name }?.color ?? AccentPreset.all[0].color
    }

    init() {
        let defaults = UserDefaults.standard
        accentName = defaults.string(forKey: Self.accentKey) ?? AccentPreset.all[0].name
        themeMode = ThemeMode(rawValue: defaults.string(forKey: Self.themeKey) ?? "") ?? .system
        libraryLayout = LibraryLayout(rawValue: defaults.string(forKey: Self.libraryLayoutKey) ?? "") ?? .list
        startTab = Self.savedStartTab
        leftHandedTabBar = defaults.bool(forKey: Self.leftHandedKey)
    }
}

#if DEBUG
extension AppSettings {
    static func selfCheck() {
        let presets = AccentPreset.all
        assert(Set(presets.map(\.name)).count == presets.count, "Two accent presets share a name")
        assert(presets[0].alternateIconName == nil, "Default Blue uses the main icon")
        assert(presets.dropFirst().allSatisfy { $0.alternateIconName == $0.name })
        assert(color(named: "Red") == presets.first { $0.name == "Red" }?.color)
        assert(presets.count == 59, "Woof Music on iPhone has 59 accents")
        assert(Set(AccentPreset.families.joined().map(\.name)) == Set(presets.map(\.name)), "Every accent is in one family")
        assert(AccentPreset.families.joined().count == presets.count, "No accent is in two families")
        assert(AccentPreset.family(of: "Lemon").first?.name == "Amber")
        assert(AccentPreset.family(of: "Ultraviolet") == AccentPreset.families[0])
        assert(color(named: "Ultraviolet") == presets[0].color)
        assert(ThemeMode.system.colorScheme == nil && ThemeMode.light.colorScheme == .light && ThemeMode.dark.colorScheme == .dark)

        // A preset whose icon isn't in the app fails silently when picked, so every name must be an icon the build lists.
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        if let alternates = icons?["CFBundleAlternateIcons"] as? [String: Any] {
            for name in presets.compactMap(\.alternateIconName) {
                assert(alternates[name] != nil, "No app icon named \(name)")
            }
        }
    }
}
#endif
