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

    /// The tabs the app can open on.
    static let startTabs: [AppTab] = [.home, .library, .subs]
}
