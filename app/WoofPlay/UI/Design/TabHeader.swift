import SwiftUI
import SwiftyTube

enum HeaderRoute: Hashable {
    case notifications, history, settings
}

/// Woof Music's TabHeaderView: the title, then its buttons.
struct TabHeader: View {
    @State private var addTaps = 0
    @State private var historyTaps = 0
    let title: String
    /// Shows a + button when set, for the Library's new playlist.
    var onAdd: (() -> Void)?
    /// Shows the Incognito button when set, for Search.
    var incognito: Binding<Bool>?
    /// Landscape: a smaller title, with the tab's filters beside it on the same row.
    var isCompact = false
    var inline: AnyView?
    @EnvironmentObject private var session: Session
    /// How far the filters fade out at each end of their row.
    private static let filterFade: CGFloat = 24

    var body: some View {
        HStack(alignment: .center) {
            titleView
            inlineFilters
            // The targets are 44 pt, so a small gap keeps the icons as far apart as they look.
            iconButtons
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, isCompact ? 0 : Layout.chipSpacing)
    }

    @ViewBuilder
    private var titleView: some View {
        ZStack(alignment: .leading) {
            if Connectivity.shared.isOffline {
                OfflineTitle()
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.7, anchor: .leading).combined(with: .opacity),
                        removal: .opacity
                    ))
            } else {
                Text(title)
                    .font(isCompact ? .title2 : .largeTitle)
                    .fontWeight(.bold)
                    .transition(.blurReplace)
            }
        }
        .animation(UIAccessibility.isReduceMotionEnabled ? .easeOut(duration: 0.2) : .smooth(duration: 0.5), value: Connectivity.shared.isOffline)
    }

    @ViewBuilder
    private var inlineFilters: some View {
        if let inline {
            ZStack(alignment: .leading) {
                // Keeps the width when the tab's filters are empty, so the icons stay on the right.
                Color.clear.frame(height: 0)
                inline
                    // The chips scroll in from under the title and out under the icons.
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.filterFade)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.filterFade)
                        }
                    }
            }
        } else {
            Spacer()
        }
    }

    @ViewBuilder
    private var iconButtons: some View {
        HStack(spacing: Layout.cardSpacing) {
            addButton
            incognitoButton
            NavigationLink(value: HeaderRoute.notifications) {
                Image(systemName: "bell")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .glyphMotion(session.unseenNotifications > 0 ? .bellRing : nil, trigger: session.unseenNotifications)
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) { badge }
                    .contentShape(.rect)
            }
            .accessibilityLabel(Self.notificationsLabel(unread: session.unseenNotifications))

            NavigationLink(value: HeaderRoute.history) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .glyphMotion(.clockBack, trigger: historyTaps)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .simultaneousGesture(TapGesture().onEnded { historyTaps += 1 })
            .accessibilityLabel("History")

            NavigationLink(value: HeaderRoute.settings) {
                Avatar(url: session.account?.thumbnailUrl, size: 28)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .overlay(alignment: .topTrailing) {
                        if AppUpdate.shared.available != nil {
                            Circle()
                                .fill(.tint)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(AppUpdate.shared.available != nil ? "Settings, update available" : "Settings")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var addButton: some View {
        if let onAdd {
            Button {
                addTaps += 1
                onAdd()
            } label: {
                Image(systemName: "plus")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .glyphMotion(.plusTurn, trigger: addTaps)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("New Playlist")
        }
    }

    @ViewBuilder
    private var incognitoButton: some View {
        if let incognito {
            Button { incognito.wrappedValue.toggle() } label: {
                Image(systemName: "eyeglasses")
                    .font(.title3)
                    .foregroundStyle(incognito.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .glyphMotion(incognito.wrappedValue ? .glassesOn : .glassesOff, trigger: incognito.wrappedValue)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(incognito.wrappedValue ? "Turn Off Incognito" : "Turn On Incognito")
            .sensoryFeedback(.selection, trigger: incognito.wrappedValue)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if let text = Self.badgeText(unread: session.unseenNotifications) {
            Text(text)
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(.tint, in: .capsule)
                .offset(x: -2, y: 2)
        }
    }

    /// The bell's count: none at zero, and "9+" past nine so the badge stays small.
    static func badgeText(unread: Int) -> String? {
        guard unread > 0 else { return nil }
        return unread > 9 ? "9+" : "\(unread)"
    }

    /// VoiceOver reads the exact count, which the badge rounds.
    static func notificationsLabel(unread: Int) -> String {
        unread > 0 ? "Notifications, \(unread) unread" : "Notifications"
    }
}

#if DEBUG
extension TabHeader {
    static func selfCheck() {
        assert(badgeText(unread: 0) == nil)
        assert(badgeText(unread: 1) == "1")
        assert(badgeText(unread: 9) == "9")
        assert(badgeText(unread: 10) == "9+")
        assert(notificationsLabel(unread: 0) == "Notifications")
        assert(notificationsLabel(unread: 12) == "Notifications, 12 unread")
    }
}
#endif

extension View {
    /// For the first screen of a tab, which shows TabHeader instead of a navigation bar.
    func tabRoot(title: String, tab: AppTab, onAdd: (() -> Void)? = nil, incognito: Binding<Bool>? = nil) -> some View {
        tabRoot(title: title, tab: tab, onAdd: onAdd, incognito: incognito) { EmptyView() }
    }

    /// The header and the tab's filters stay on top while the page scrolls under Woof Music's fade.
    func tabRoot<Filters: View>(title: String, tab: AppTab, onAdd: (() -> Void)? = nil, incognito: Binding<Bool>? = nil, @ViewBuilder filters: () -> Filters) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            TabRootBar(title: title, onAdd: onAdd, incognito: incognito, filters: filters())
            .background {
                LinearGradient(
                    stops: [
                        .init(color: Color(.systemBackground).opacity(0.92), location: 0),
                        .init(color: Color(.systemBackground).opacity(0.7), location: 0.6),
                        .init(color: Color(.systemBackground).opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .padding(.bottom, -Layout.headerFadeOverhang)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
        }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(TabDestinations(tab: tab))
    }
}

/// The header and filters of a tab: stacked upright, one row in landscape so the page keeps its height.
private struct TabRootBar<Filters: View>: View {
    let title: String
    let onAdd: (() -> Void)?
    let incognito: Binding<Bool>?
    let filters: Filters
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    // Filters ask YouTube for a new page, which can't happen offline.
    private var showsFilters: Bool { !Connectivity.shared.isOffline }

    var body: some View {
        if verticalSizeClass == .compact {
            TabHeader(title: title, onAdd: onAdd, incognito: incognito, isCompact: true, inline: showsFilters ? AnyView(filters) : nil)
        } else {
            VStack(spacing: 0) {
                TabHeader(title: title, onAdd: onAdd, incognito: incognito)
                if showsFilters { filters }
            }
        }
    }
}
