import UIKit

// ponytail: relies on the tab bar drawing its icons in UIImageViews. If an iOS update
// changes that, no icon is found and taps simply don't animate.

/// Woof Music's tab bounce. SwiftUI's `Tab` ignores `.symbolEffect`, so this finds the tab bar's
/// own image views and bounces them. iOS replaces the bounce with a fade under Reduce Motion.
@MainActor
enum TabIconMotion {
    static func bounce(_ tab: AppTab) {
        // Next run loop: the tab bar first swaps in the selected icon.
        DispatchQueue.main.async {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            for icon in windows.flatMap({ icons(named: tab.symbol, in: $0) }) {
                icon.addSymbolEffect(.bounce.down)
            }
        }
    }

    /// Image views inside a `UITabBar` that show the SF Symbol `symbol`.
    private static func icons(named symbol: String, in view: UIView, insideTabBar: Bool = false) -> [UIImageView] {
        let inside = insideTabBar || view is UITabBar
        var found: [UIImageView] = []
        if inside, let imageView = view as? UIImageView, shows(symbol, imageView.image) {
            found.append(imageView)
        }
        return found + view.subviews.flatMap { icons(named: symbol, in: $0, insideTabBar: inside) }
    }

    /// UIKit has no public symbol name; a symbol image's description reads `…(system: safari)…`.
    /// The tab bar can swap in the filled version.
    private static func shows(_ symbol: String, _ image: UIImage?) -> Bool {
        guard let image, image.isSymbolImage else { return false }
        return ["\(symbol))", "\(symbol).fill)"].contains { image.description.contains("system: \($0)") }
    }
}

#if DEBUG
extension TabIconMotion {
    static func selfCheck() {
        for tab in [AppTab.home, .library, .subs, .search] {
            let bar = UITabBar()
            let button = UIView()
            let icon = UIImageView(image: UIImage(systemName: tab.symbol)?.applyingSymbolConfiguration(.init(pointSize: 24, weight: .semibold)))
            button.addSubview(icon)
            bar.addSubview(button)
            assert(icons(named: tab.symbol, in: bar) == [icon], "No icon found for \(tab.title)")
            assert(icons(named: tab.symbol, in: button).isEmpty, "Only the tab bar's icons bounce")
        }
        assert(shows("safari", UIImage(systemName: "safari.fill")))
        assert(!shows("play.square.stack", UIImage(systemName: "rectangle.stack.badge.play")))
    }
}
#endif
