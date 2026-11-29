import Network
import SwiftUI
import SwiftyTube

/// Whether the phone can reach the internet. iOS doesn't tell apps about airplane mode itself,
/// so a dead zone and airplane mode look the same here, which is what the app needs.
@MainActor @Observable
final class Connectivity {
    static let shared = Connectivity()

    private(set) var isOffline = false

    private let monitor = NWPathMonitor()
    private var pending: Task<Void, Never>?

    /// A dropped connection often comes back within a second, while switching from Wi-Fi to cellular.
    private static let offlineDelay = Duration.seconds(1)

    private init() {
        monitor.pathUpdateHandler = { path in
            let isOnline = path.status == .satisfied
            Task { @MainActor in Connectivity.shared.update(isOnline: isOnline) }
        }
        monitor.start(queue: DispatchQueue(label: "com.laskywolf.woofplay.network"))
    }

    private func update(isOnline: Bool) {
        pending?.cancel()
        if isOnline {
            isOffline = false
            return
        }
        pending = Task {
            try? await Task.sleep(for: Self.offlineDelay)
            guard !Task.isCancelled else { return }
            isOffline = true
        }
    }
}

/// Takes the tab's title while offline: a pup asleep next to the word Offline, on a grey badge
/// that swells and settles with the pup's breath.
/// Where the header's buttons leave no room for the word on one line, the pup sleeps alone on it.
struct OfflineTitle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathes = false

    /// How much the badge grows on each breath in.
    private static let breathScale = 1.035
    private static let radius: CGFloat = 16

    var body: some View {
        ViewThatFits(in: .horizontal) {
            badge {
                SleepingPup()
                Text("Offline")
                    .font(.title.weight(.heavy))
                    .lineLimit(1)
            }
            badge { SleepingPup() }
        }
        .scaleEffect(breathes ? Self.breathScale : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: SleepingPup.zCycle / 2).repeatForever(autoreverses: true)) { breathes = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Offline")
        .accessibilityAddTraits(.isHeader)
    }

    /// The grey of the filter chips, so the badge belongs to the app instead of looking like an alert.
    private func badge<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) { content() }
            .padding(.leading, 10)
            .padding(.trailing, 16)
            .padding(.vertical, 5)
            .background(Color(.systemGray5), in: .rect(cornerRadius: Self.radius, style: .continuous))
    }
}

/// The offline mark: the green pup curled up asleep, with z's in the app's accent floating up from its head.
struct SleepingPup: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathes = false

    /// The part of the drawing the pup fills, in its own units.
    private static let box = CGRect(x: 10, y: 22, width: 106, height: 54)
    private static let scale: CGFloat = 0.68
    /// One z every this many seconds, three in the air at a time.
    static let zCycle = 3.2

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.scaleBy(x: Self.scale, y: Self.scale)
                context.translateBy(x: -Self.box.minX, y: -Self.box.minY)
                PupBrush(context: context).drawAsleep()
            }
            .scaleEffect(x: 1, y: breathes ? 1.06 : 1, anchor: .bottom)
            if reduceMotion {
                z(progress: 0.35)
            } else {
                TimelineView(.animation) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    ZStack(alignment: .topLeading) {
                        ForEach(0..<3, id: \.self) { index in
                            let phase = (time / Self.zCycle + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                            z(progress: phase)
                        }
                    }
                }
            }
        }
        .frame(width: Self.box.width * Self.scale, height: Self.box.height * Self.scale)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Self.zCycle / 2).repeatForever(autoreverses: true)) { breathes = true }
        }
    }

    /// A z rising from the pup's head: it grows, drifts right and fades.
    private func z(progress: Double) -> some View {
        let fadeIn = min(progress / 0.2, 1)
        return Text("z")
            .font(.system(size: 15, weight: .heavy, design: .rounded))
            .foregroundStyle(.tint)
            .scaleEffect(0.6 + 0.55 * progress)
            .opacity(fadeIn * (1 - progress))
            .offset(x: 64 + 14 * progress, y: -8 - 22 * progress)
    }
}

/// Home while offline, the only page then, with the tab bar hidden: a game to pass the time,
/// then Library's shortcuts. Downloads opens what's saved on the phone; the other two need a connection.
struct OfflinePage: View {
    @ObservedObject private var store = DownloadStore.shared
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Landscape has little height, so short rows leave more of it to the game.
    private var isLandscape: Bool { verticalSizeClass == .compact }

    /// How faded a shortcut that can't open offline is.
    private static let unavailableOpacity = 0.45

    var body: some View {
        // Doesn't scroll: the game takes all the height the shortcuts leave.
        VStack(spacing: 0) {
            SignalCatchCard()
                .padding(.top, Layout.contentTopGap)
                .frame(maxHeight: .infinity)
            HStack(spacing: Layout.chipSpacing) {
                unavailable(ShortcutTile(kind: .liked, subtitle: "Online only", isWide: isLandscape))
                unavailable(ShortcutTile(kind: .watchLater, subtitle: "Online only", isWide: isLandscape))
                ZoomLink(wholeLabel: true) {
                    DownloadsView().toolbarVisibility(.hidden, for: .tabBar)
                } label: {
                    ShortcutTile(
                        kind: .downloads,
                        subtitle: store.importing > 0 ? "Adding files…" : store.items.isEmpty ? "Nothing saved" : "\(store.items.count) \(store.items.count == 1 ? "video" : "videos")",
                        isWide: isLandscape
                    )
                }
                .buttonStyle(ZoomPressStyle())
                // As on Library's Downloads tile: files from the phone play offline too.
                .contextMenu {
                    Button("Add Files…", systemImage: "folder.badge.plus") { FilePicker.shared.present() }
                }
            }
            .padding(.horizontal, Layout.screenPadding)
            .padding(.bottom, Layout.sectionGap)
        }
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    private func unavailable(_ tile: ShortcutTile) -> some View {
        tile
            .grayscale(1)
            .opacity(Self.unavailableOpacity)
            .accessibilityHint("Needs a connection")
    }
}
