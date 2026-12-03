import SwiftUI

/// Opens last month's Woof Recap, in `fallback`'s place. It's there for the first days of a month,
/// unless last month has nothing to show, watching isn't recorded, or ✕ hid it.
struct RecapHomeCard<Fallback: View>: View {
    @ViewBuilder let fallback: Fallback

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(SearchSettings.tracksWatchHistoryKey) private var tracksWatchHistory = true
    @AppStorage(SearchSettings.incognitoKey) private var isIncognito = false
    /// When the month that ✕ hid began.
    @AppStorage("recap.dismissedMonth") private var dismissedMonth = 0.0
    @State private var hasHistory = false
    @State private var shown: RecapPeriod?

    private let period = Recap.lastMonth()

    /// How many days at the start of a month have the card.
    private static var visibleDays: Int { 7 }
    private static var height: CGFloat { 132 }

    /// Landscape's column is narrow, and the largest text needs the whole width.
    private var pupWidth: CGFloat {
        if dynamicTypeSize.isAccessibilitySize { return 0 }
        return verticalSizeClass == .compact ? 72 : 126
    }

    private var isWaiting: Bool {
        Recap.calendar.component(.day, from: Recap.now) <= Self.visibleDays
            && dismissedMonth != period.start.timeIntervalSince1970
            && tracksWatchHistory && !isIncognito
    }

    var body: some View {
        // A stack, because the task and the story need something that stays, and the fallback can be empty.
        VStack(spacing: 0) {
            if isWaiting, hasHistory {
                card.transition(.opacity)
            } else {
                fallback.transition(.opacity)
            }
        }
        // Again when YouTube's history brings something, because the app can open before the account is known.
        .task(id: "\(isWaiting) \(AccountHistory.shared.changes)") {
            guard isWaiting, !hasHistory else { return }
            let found = await Recap.hasHistory(in: period)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.35)) { hasHistory = found }
        }
        .recapStory($shown)
    }

    private var card: some View {
        let look = colorScheme == .dark ? WelcomeLook.dark : WelcomeLook.light
        let month = Recap.monthName(period)
        return Button {
            shown = RecapPeriod(interval: period)
        } label: {
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                Text("Your \(month) recap is ready")
                    .font(.bricolage(21, relativeTo: .title3))
                Text("Your time, top channel and new badges")
                    .font(.subheadline)
            }
            .foregroundStyle(look.ink)
            .multilineTextAlignment(.leading)
            .padding(.vertical, Layout.screenPadding)
            .padding(.leading, pupWidth == 0 ? Layout.screenPadding : pupWidth + Layout.rowSpacing)
            .padding(.trailing, 48)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
            // Only its top half fits, so it looks out over the card's edge.
            .background(alignment: .topLeading) {
                if pupWidth > 0 {
                    StandingPup()
                        .frame(width: pupWidth)
                        .padding(6)
                }
            }
            .clipShape(.rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(.smooth(duration: 0.3)) { dismissedMonth = period.start.timeIntervalSince1970 }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(look.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(ZoomPressStyle())
            .accessibilityLabel("Hide the \(month) recap")
        }
        .homeCardBackground(look.ground)
    }
}

/// What the Profile page shows of Woof Recap.
@MainActor @Observable
final class RecapShelf {
    /// The newest earned first, then the closest to being earned.
    fileprivate var badges: [RecapBadge] = []
    fileprivate var showsAllBadges = false
    fileprivate var hasLastMonth = false
    fileprivate var period: RecapPeriod?
    fileprivate var badge: RecapBadge?

    fileprivate var earnedCount: Int { badges.filter(\.isEarned).count }

    fileprivate func load() async {
        AccountHistory.shared.start()
        let loaded = await Recap.badges() ?? []
        guard !Task.isCancelled else { return }
        badges = loaded.sorted { first, second in
            if let day = first.earnedOn, let otherDay = second.earnedOn { return day > otherDay }
            if first.isEarned != second.isEarned { return first.isEarned }
            return first.progress > second.progress
        }
        let found = await Recap.hasHistory(in: Recap.lastMonth())
        if !Task.isCancelled { hasLastMonth = found }
    }
}

extension View {
    /// Loads the shelf and opens what's tapped on it. It goes on the list, because a row's own sheet
    /// and loading end when the row scrolls away.
    func recapShelf(_ shelf: RecapShelf) -> some View {
        modifier(RecapShelfPages(shelf: shelf))
    }
}

private struct RecapShelfPages: ViewModifier {
    @Bindable var shelf: RecapShelf

    func body(content: Content) -> some View {
        content
            // Also when a recap closes, or when syncing or YouTube's history brings something, so the badges match.
            .task(id: "\(shelf.period == nil) \(WatchSync.shared.changes) \(AccountHistory.shared.changes)") { await shelf.load() }
            .recapStory($shelf.period)
            .sheet(item: $shelf.badge) { badge in
                RecapBadgeDetail(badge: badge)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
    }
}

/// The recaps and the badges, as sections of the Profile page.
struct RecapSections: View {
    let shelf: RecapShelf

    @AppStorage(SearchSettings.tracksWatchHistoryKey) private var tracksWatchHistory = true
    @AppStorage(SearchSettings.incognitoKey) private var isIncognito = false

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 3)
    /// Three rows, so the accounts under them stay close.
    private static let firstBadges = 9

    var body: some View {
        Section {
            Group {
                row("This Month’s Recap", Recap.thisMonth())
                if shelf.hasLastMonth {
                    let last = Recap.lastMonth()
                    row("\(Recap.monthName(last)) Recap", last)
                }
            }
            .disabled(isIncognito || !tracksWatchHistory)
            // YouTube's own, so it needs the account but not WoofPlay's history.
            NavigationLink {
                YouTubeRecapPage()
            } label: {
                Label("YouTube Recap", systemImage: "sparkles")
            }
            .disabled(isIncognito)
        } header: {
            Text("Woof Recap")
        } footer: {
            privacyFooter
        }

        badgesSection
    }

    @ViewBuilder
    private var privacyFooter: some View {
        if isIncognito {
            Text("Turn off Incognito to see your recaps.")
        } else if !tracksWatchHistory {
            Text("Turn on Track Watch History in Settings › Privacy to see your recaps.")
        }
    }

    @ViewBuilder
    private var badgesSection: some View {
        if !shelf.badges.isEmpty {
            Section {
                LazyVGrid(columns: Self.columns, spacing: 18) {
                    ForEach(shelf.showsAllBadges ? shelf.badges : Array(shelf.badges.prefix(Self.firstBadges))) { badge in
                        Button { shelf.badge = badge } label: { RecapBadgeTile(badge: badge) }
                            .buttonStyle(ZoomPressStyle())
                    }
                }
                .padding(.vertical, Layout.chipSpacing)
                .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                .listRowSeparator(.hidden)
                Button(shelf.showsAllBadges ? "Show Fewer Badges" : "Show All \(shelf.badges.count) Badges") {
                    shelf.showsAllBadges.toggle()
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            } header: {
                Text("Badges, \(shelf.earnedCount) of \(shelf.badges.count)")
            } footer: {
                if AccountHistory.shared.isReading {
                    Text("Reading your YouTube history. Your badges update as it goes.")
                } else {
                    Text("They count this account’s YouTube history and what you watch in WoofPlay, on all your devices if Sync is on. Tap a badge to see if it only counts WoofPlay.")
                }
            }
        }
    }

    private func row(_ title: String, _ interval: DateInterval) -> some View {
        Button {
            shelf.period = RecapPeriod(interval: interval)
        } label: {
            HStack {
                Label {
                    Text(title).foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "calendar").foregroundStyle(.tint)
                }
                Spacer(minLength: Layout.chipSpacing)
                Image(systemName: "play.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
    }
}

private struct RecapBadgeTile: View {
    let badge: RecapBadge

    var body: some View {
        VStack(spacing: 2) {
            Sticker(art: badge.kind.art, isMissing: !badge.isEarned)
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text(badge.kind.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(badge.isEarned ? "Earned" : badge.progressText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !badge.isEarned {
                ProgressView(value: badge.progress)
                    .frame(width: 64)
                    .padding(.top, Layout.cardSpacing)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct RecapBadgeDetail: View {
    let badge: RecapBadge

    var body: some View {
        ScrollView {
            VStack(spacing: Layout.rowSpacing) {
                Sticker(art: badge.kind.art, isMissing: !badge.isEarned)
                    .frame(width: 188, height: 188)
                    .accessibilityHidden(true)
                Text(badge.kind.name)
                    .font(.bricolage(28, relativeTo: .title))
                    .accessibilityAddTraits(.isHeader)
                Text(badge.kind.summary)
                    .font(.body)
                    .foregroundStyle(.secondary)
                if let day = badge.earnedOn {
                    Text("Earned on \(Recap.dayName(day))").font(.headline)
                } else {
                    ProgressView(value: badge.progress)
                        .frame(width: 220)
                        .accessibilityHidden(true)
                    Text(badge.progressText).font(.headline)
                }
                if badge.kind.onlyCountsWoofPlay {
                    Text("WoofPlay can’t get what this badge needs from YouTube’s history, so it only counts what you watch in WoofPlay.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(Layout.screenPadding)
            .padding(.top, Layout.screenPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
