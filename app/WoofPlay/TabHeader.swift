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
            // The targets are 44 pt, so a small gap keeps the icons as far apart as they look.
            HStack(spacing: Layout.cardSpacing) {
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
                NavigationLink(value: HeaderRoute.notifications) {
                    Image(systemName: "bell")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .glyphMotion(session.unseenNotifications > 0 ? .bellRing : nil, trigger: session.unseenNotifications)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) { badge }
                        .contentShape(.rect)
                }
                .accessibilityLabel(session.unseenNotifications > 0 ? "Notifications, \(session.unseenNotifications) unread" : "Notifications")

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
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, isCompact ? 0 : Layout.chipSpacing)
    }

    @ViewBuilder
    private var badge: some View {
        if session.unseenNotifications > 0 {
            Text(session.unseenNotifications > 9 ? "9+" : "\(session.unseenNotifications)")
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(.tint, in: .capsule)
                .offset(x: -2, y: 2)
        }
    }
}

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

/// Woof Music's FilterChipBar.
struct FilterChips: View {
    let titles: [String]
    let selected: String?
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Layout.chipSpacing) {
                ForEach(titles, id: \.self) { title in
                    Button {
                        onTap(title)
                    } label: {
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(selected == title ? Color.white : Color.primary)
                            .padding(.horizontal, Layout.screenPadding)
                            .padding(.vertical, Layout.rowPadding)
                            .frame(minHeight: Layout.controlHeight)
                            .background {
                                if selected == title {
                                    Capsule().fill(.tint)
                                } else {
                                    Capsule().fill(Color(.systemGray5))
                                }
                            }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(ZoomPressStyle())
                }
            }
            .animation(.smooth(duration: 0.25), value: selected)
            .padding(.horizontal, Layout.screenPadding)
            .padding(.vertical, Layout.chipSpacing)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}
