import SwiftUI

/// The same presets as Woof Music's SettingsStore.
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
        AccentPreset(name: "Red", color: Color(red: 0.91, green: 0.22, blue: 0.22)),
        AccentPreset(name: "Orange", color: Color(red: 0.95, green: 0.45, blue: 0.13)),
        AccentPreset(name: "Amber", color: Color(red: 0.98, green: 0.70, blue: 0.15)),
        AccentPreset(name: "Green", color: Color(red: 0.18, green: 0.72, blue: 0.32)),
        AccentPreset(name: "Teal", color: Color(red: 0.12, green: 0.65, blue: 0.60)),
        AccentPreset(name: "Cyan", color: Color(red: 0.15, green: 0.70, blue: 0.90)),
        AccentPreset(name: "Purple", color: Color(red: 0.60, green: 0.35, blue: 0.90)),
        AccentPreset(name: "Pink", color: Color(red: 0.94, green: 0.35, blue: 0.66)),
        AccentPreset(name: "Indigo", color: Color(red: 0.33, green: 0.40, blue: 0.95)),
        AccentPreset(name: "Lime", color: Color(red: 0.55, green: 0.75, blue: 0.20)),
        AccentPreset(name: "Brown", color: Color(red: 0.62, green: 0.43, blue: 0.30))
    ]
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
        assert(color(named: "Red") == presets[1].color)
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
