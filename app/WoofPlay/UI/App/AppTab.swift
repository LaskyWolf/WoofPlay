enum AppTab: String, Hashable {
    // The raw values are saved as the start tab, so they keep their old names.
    case home = "Home", library = "Library", subs = "Subs", search = "Search"

    var title: String {
        switch self {
        case .home: "Explore"
        case .library: "Library"
        case .subs: "Following"
        case .search: "Search"
        }
    }

    var symbol: String {
        switch self {
        case .home: "safari"
        case .library: "play.square.stack"
        case .subs: "rectangle.stack.badge.play"
        case .search: "magnifyingglass"
        }
    }

    /// The tabs the app can open on.
    static let startTabs: [AppTab] = [.home, .library, .subs]
}

#if DEBUG
extension AppTab {
    static func selfCheck() {
        // Saved as the start tab: a renamed raw value would send everyone back to Explore.
        assert([AppTab.home, .library, .subs, .search].map(\.rawValue) == ["Home", "Library", "Subs", "Search"])
        assert(!startTabs.contains(.search), "The app can't open on Search")
        assert(AppTab(rawValue: "Home") == .home)
    }
}
#endif
