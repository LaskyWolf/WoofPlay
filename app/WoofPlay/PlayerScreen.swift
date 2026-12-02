import AVKit
import SwiftUI
import SwiftyTube

/// The floating card above the tabs, for a video or a Short. It can be flicked off the side, leaving a small handle.
struct PlayerOverlay: View {
    static let zoomSource = "player"

    let zoom: Namespace.ID
    @Environment(Router.self) private var router
    @State private var dragOffset = CGSize.zero
    @State private var isMiniLeading = false
    @State private var isMiniTop = false
    @State private var isDocked = false

    /// The title, pause and close strip under the mini video.
    private static let miniStripHeight: CGFloat = 44
    /// The glass shows this far around the video.
    private static let miniInset = Layout.rowPadding
    /// Follows the video's corners, so the glass stays the same width around them.
    private static let cardRadius = Layout.tileRadius + miniInset
    private static let miniMargin: CGFloat = 12
    /// Keeps the miniplayer just above the tab bar, which sits outside this view's safe area.
    private static let tabBarClearance: CGFloat = 58
    private static let handleSize = CGSize(width: 44, height: 96)
    /// The rest of the handle stays off screen, so it reads as attached to the edge.
    private static let handleVisibleWidth: CGFloat = 24

    /// The Short in the card. The card stays under its page, because the page zooms out of it and back in.
    private var short: ShortsModel? { router.shortsModel }
    private var miniPlayerObject: MpvPlayer { short?.player ?? router.player }
    private var miniVideo: YouTubeVideo? { short?.currentVideo ?? router.current }
    private var miniSize: CGSize { short == nil ? CGSize(width: 192, height: 108) : CGSize(width: 108, height: 192) }
    private var miniCardWidth: CGFloat { miniSize.width + Self.miniInset * 2 }
    private var miniCardHeight: CGFloat { Self.miniInset + miniSize.height + Self.miniStripHeight }

    var body: some View {
        GeometryReader { geometry in
            if router.current != nil || short != nil {
                content(geometry)
            }
        }
        .ignoresSafeArea(.keyboard)
        .accessibilityHidden(router.isExpanded || router.shortsRoute != nil)
        .onChange(of: router.isExpanded || router.shortsRoute != nil) { _, expanded in
            if expanded { isDocked = false }
        }
    }

    private func content(_ geometry: GeometryProxy) -> some View {
        let insets = geometry.safeAreaInsets
        let screen = CGSize(
            width: geometry.size.width + insets.leading + insets.trailing,
            height: geometry.size.height + insets.top + insets.bottom
        )
        let mini = CGPoint(
            x: isMiniLeading ? Self.miniMargin : screen.width - miniCardWidth - Self.miniMargin,
            y: isMiniTop ? insets.top + Self.miniMargin : screen.height - miniCardHeight - insets.bottom - Self.tabBarClearance
        )
        let hiddenX = isMiniLeading ? -miniCardWidth - Self.miniMargin : screen.width + Self.miniMargin

        return ZStack(alignment: .topLeading) {
            card(origin: mini, screen: screen)
                .offset(x: isDocked ? hiddenX : mini.x + dragOffset.width, y: mini.y + dragOffset.height)
            if isDocked {
                handle
                    .offset(
                        x: isMiniLeading ? Self.handleVisibleWidth - Self.handleSize.width : screen.width - Self.handleVisibleWidth,
                        y: mini.y + (miniCardHeight - Self.handleSize.height) / 2
                    )
                    .transition(.opacity)
            }
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .animation(.snappy, value: isDocked)
        .ignoresSafeArea()
    }

    private func card(origin: CGPoint, screen: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.cardRadius, style: .circular)
        let isShort = short != nil
        return ZStack(alignment: .topLeading) {
            AmbientImage(
                player: miniPlayerObject,
                video: miniVideo,
                storyboard: isShort ? nil : router.storyboard,
                isPaused: isShort ? router.isShortsPageOnScreen : router.isWatchPageOnScreen
            )
            .frame(width: miniCardWidth, height: miniCardHeight)
            .clipped()
            .blur(radius: 24, opaque: true)
            .saturation(1.4)
            .opacity(0.7)
            .clipShape(shape)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            Color.clear.glassEffect(.regular, in: shape)

            MpvVideoView(player: miniPlayerObject, isActive: isShort ? !router.isShortsPageOnScreen : !router.isWatchPageOnScreen)
                .id(isShort)
                .overlay { VideoPoster(player: miniPlayerObject, video: miniVideo) }
                .overlay { MovingVideoCover(video: miniVideo, fills: isShort) }
                .frame(width: miniSize.width, height: miniSize.height)
                .background(.black)
                .clipShape(.rect(cornerRadius: Layout.tileRadius, style: .continuous))
                .padding(Self.miniInset)
                .allowsHitTesting(false)

            MiniControls(
                player: miniPlayerObject,
                // A Short's narrow card has no room for the title.
                title: isShort ? nil : miniVideo?.title,
                videoAreaHeight: Self.miniInset + miniSize.height,
                onExpand: {
                    if isShort {
                        router.expandShorts()
                    } else {
                        router.isExpanded = true
                    }
                },
                onClose: { closeMini(isShort: isShort) },
                onDragChanged: { value in dragOffset = value.translation },
                onDragEnded: { value in finishMiniDrag(value, origin: origin, screen: screen, isShort: isShort) }
            )

            CardEdgeProgress(clock: miniPlayerObject.clock, player: miniPlayerObject, radius: Self.cardRadius)
        }
        .frame(width: miniCardWidth, height: miniCardHeight)
        .matchedTransitionSource(id: Self.zoomSource, in: zoom) { source in
            source.clipShape(.rect(cornerRadius: Self.cardRadius))
        }
    }

    private var handle: some View {
        Button {
            isDocked = false
        } label: {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(white: 0.19))
                .overlay(alignment: .leading) {
                    HandleChevron()
                        .stroke(Color(white: 0.75), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .frame(width: 8, height: 26)
                        .padding(.leading, 8)
                }
                .frame(width: Self.handleSize.width, height: Self.handleSize.height)
                .scaleEffect(x: isMiniLeading ? -1 : 1)
                // Reaches 44 pt, using the space next to the visible part.
                .contentShape(Rectangle().inset(by: -Layout.rowSpacing))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show Video")
    }

    private func closeMini(isShort: Bool) {
        if isShort {
            router.closeShorts()
        } else {
            router.close()
        }
    }

    /// Snaps to the corner the flick is heading for. A flick past the screen's side hides the card,
    /// and one past the bottom edge closes it.
    private func finishMiniDrag(_ value: DragGesture.Value, origin: CGPoint, screen: CGSize, isShort: Bool) {
        let endX = origin.x + value.predictedEndTranslation.width + miniCardWidth / 2
        let endY = origin.y + value.predictedEndTranslation.height + miniCardHeight / 2
        if endY > screen.height {
            withAnimation(.snappy) {
                dragOffset.height = screen.height - origin.y
            } completion: {
                closeMini(isShort: isShort)
                dragOffset = .zero
            }
            return
        }
        withAnimation(.snappy) {
            isMiniLeading = endX < screen.width / 2
            isMiniTop = endY < screen.height / 2
            isDocked = endX < 0 || endX > screen.width
            dragOffset = .zero
        }
    }
}

/// Points at the side of the screen the card comes back from, like the system's Picture in Picture.
private struct HandleChevron: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

/// The video page. It opens with the system zoom from the tapped cover or the floating card, which also
/// gives it the system's swipe down to close.
struct WatchPage: View {
    @Environment(Router.self) private var router
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showsComments = false
    @State private var pullDistance: CGFloat = 0
    /// Pinching out crops the video to fill the whole screen in full screen.
    @State private var fillsScreen = false

    private var isFullscreen: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            video
                .gesture(PlayerDismissGesture.closing(isEnabled: !isFullscreen, distance: $pullDistance) { router.isExpanded = false })
                // Over the page below, so the LIVE tag's lower half shows.
                .zIndex(1)
            if !isFullscreen {
                ScrollView {
                    WatchDetailsView(showsComments: $showsComments)
                }
            }
        }
        .background(alignment: .top) {
            // It stays in place while resting, so it comes back with its colours instead of the poster's.
            ZStack(alignment: .top) {
                Color(.systemBackground)
                AmbientBackdrop(
                    player: router.player,
                    video: router.current,
                    storyboard: router.storyboard,
                    isPaused: isFullscreen
                )
                .opacity(isFullscreen ? 0 : 1)
                if isFullscreen {
                    Color.black
                }
            }
            .ignoresSafeArea()
        }
        .offset(y: pullDistance)
        .statusBarHidden(isFullscreen)
        .persistentSystemOverlays(isFullscreen ? .hidden : .automatic)
        // The timeline sits on the bottom edge in full screen, where a sideways swipe switches apps.
        // This makes iOS ask for a second swipe there, so scrubbing never leaves the app.
        .defersSystemGestures(on: isFullscreen ? .bottom : [])
        .sheet(isPresented: $showsComments) {
            if let token = router.details?.commentsToken {
                CommentsSheet(token: token)
            }
        }
        .routerPresentations(router, isActive: true)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            Orientation.unlockIfHeldUpright()
        }
        // The phone can lock again while paused, like every other video app.
        .onReceive(router.player.$isPaused.removeDuplicates()) { paused in
            UIApplication.shared.isIdleTimerDisabled = !paused
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var video: some View {
        VideoArea(isFullscreen: isFullscreen) {
            ZStack {
                MpvVideoView(player: router.player, isActive: router.isWatchPageOnScreen, fills: isFullscreen && fillsScreen)
                    .overlay { VideoPoster(player: router.player, video: router.current) }
                    .background(.black)
                    .allowsHitTesting(false)
                    .ignoresSafeArea(edges: isFullscreen ? .all : [])
                MovingVideoCover(video: router.current, fills: isFullscreen && fillsScreen)
                    .ignoresSafeArea(edges: isFullscreen ? .all : [])
                CaptionOverlay(clock: router.player.clock, cues: router.captionCues, isFullscreen: isFullscreen)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                PlayerControls(player: router.player, sleepTimer: router.sleepTimer, isFullscreen: isFullscreen, fillsScreen: $fillsScreen)
                SponsorSkipButton()
                if let stream = router.twitchStream {
                    TwitchAdBadge(stream: stream)
                }
                if router.isLive {
                    LiveTag(player: router.player)
                        // Half over the video's lower edge on the page; inside the picture in full screen.
                        .alignmentGuide(.bottom) { [isFullscreen] tag in
                            isFullscreen ? tag.height + Layout.screenPadding : tag.height / 2
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, Layout.screenPadding)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// The picture that was showing when the zoom started, over the video on both the page and the card.
struct MovingVideoCover: View {
    let video: YouTubeVideo?
    var fills = false
    @Environment(Router.self) private var router

    var body: some View {
        Group {
            if router.isVideoMoving {
                Color.black
                    .overlay {
                        if let still = router.stillFrame {
                            Image(uiImage: still).resizable().aspectRatio(contentMode: fills ? .fill : .fit)
                        } else if let video {
                            VideoCoverImage(url: video.thumbnailURL, videoId: video.videoId, isShort: video.isShort, maxPixels: 640)
                        }
                    }
                    .clipped()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .transaction { $0.animation = nil }
    }
}

/// All the space in full screen, otherwise the page's width at 16:9.
/// One view for both, so the video and its controls survive the rotation.
private struct VideoArea: SwiftUI.Layout {
    let isFullscreen: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: isFullscreen ? proposal.height ?? 0 : width * 9 / 16)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Woof Music's pull-down to close: the page follows the finger and closes when released far or
/// fast enough. It goes first, because the system's own pull-down often loses to the buttons and
/// sliders: every other gesture except taps and long presses waits until this one has decided
/// the touch isn't a downward pull.
struct PlayerDismissGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ distance: CGFloat, _ velocity: CGFloat) -> Void

    /// Far enough, a fifth of the screen, or a quick flick closes.
    @MainActor
    static func closing(isEnabled: Bool, distance: Binding<CGFloat>, onClose: @escaping () -> Void) -> PlayerDismissGesture {
        PlayerDismissGesture(isEnabled: isEnabled) { pulled in
            distance.wrappedValue = max(0, pulled)
        } onEnded: { pulled, velocity in
            if pulled > UIScreen.main.bounds.height * 0.2 || (pulled > 20 && velocity > 800) {
                // The page stays where the finger left it, so the closing zoom starts from there.
                onClose()
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { distance.wrappedValue = 0 }
            }
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.maximumNumberOfTouches = 1
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        // Window coordinates: the page moves while dragged, the window doesn't.
        let distance = recognizer.translation(in: nil).y
        switch recognizer.state {
        case .began, .changed:
            onChanged(distance)
        case .ended:
            onEnded(distance, recognizer.velocity(in: nil).y)
        case .cancelled, .failed:
            onEnded(0, 0)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return velocity.y > 0 && velocity.y > abs(velocity.x)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(other is UITapGestureRecognizer || other is UILongPressGestureRecognizer)
        }
    }
}

/// YouTube's ambient mode in Woof Music's style: the part of the video playing now, blurred
/// and fading into the page.
private struct AmbientBackdrop: View {
    let player: MpvPlayer
    let video: YouTubeVideo?
    let storyboard: Storyboard?
    let isPaused: Bool

    private static let height: CGFloat = 560

    var body: some View {
        AmbientImage(player: player, video: video, storyboard: storyboard, isPaused: isPaused)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .clipped()
        .blur(radius: 50, opaque: true)
        .saturation(1.4)
        .opacity(0.65)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.25), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A frame of the video that follows the picture, or the poster until one loads.
struct AmbientImage: View {
    @ObservedObject private var clock: PlayerClock
    private let player: MpvPlayer
    let video: YouTubeVideo?
    let storyboard: Storyboard?
    /// Nothing can see it, so it keeps the frame it has.
    let isPaused: Bool

    /// Seconds between frames. The clock ticks far more often, so only this view redraws with it.
    private static let refresh = 3.0
    @Environment(\.scenePhase) private var scenePhase

    init(player: MpvPlayer, video: YouTubeVideo?, storyboard: Storyboard?, isPaused: Bool) {
        clock = player.clock
        self.player = player
        self.video = video
        self.storyboard = storyboard
        self.isPaused = isPaused
    }

    var body: some View {
        AmbientFrame(player: player, moment: isPaused || scenePhase != .active ? nil : (clock.time / Self.refresh).rounded(.down) * Self.refresh, video: video, storyboard: storyboard)
    }
}

private struct AmbientFrame: View {
    let player: MpvPlayer
    let moment: Double?
    let video: YouTubeVideo?
    let storyboard: Storyboard?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame: UIImage?

    private static let liveFrameWidth: CGFloat = 160
    private static let fade = 0.6

    var body: some View {
        ZStack {
            if let frame {
                Image(uiImage: frame).resizable().scaledToFill().transition(.opacity).id(frame)
            } else if let video {
                VideoCoverImage(url: video.thumbnailURL, videoId: video.videoId, isShort: video.isShort, maxPixels: 320)
            }
        }
        .onChange(of: video?.videoId) { frame = nil }
        .task(id: "\(video?.videoId ?? "")|\(moment ?? -1)|\(storyboard?.urlTemplate ?? "")") { await loadFrame() }
    }

    private func loadFrame() async {
        guard let moment, !reduceMotion, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let player = player
        if let live = await offMain({ player.currentFrame(width: Self.liveFrameWidth) }) {
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: Self.fade)) { frame = live }
            return
        }
        // The video can't give a frame while it's off, so this falls back on YouTube's preview sheets.
        guard let still = await storyboardFrame(at: moment) else { return }
        withAnimation(.easeInOut(duration: 1)) { frame = still }
    }

    private func storyboardFrame(at moment: Double) async -> UIImage? {
        guard let storyboard else { return nil }
        let spot = storyboard.frame(at: moment)
        guard let url = spot.url?.absoluteString else { return nil }
        var image = ImageStore.image(for: url)
        if image == nil { image = try? await ImageStore.load(url) }
        guard !Task.isCancelled, let sheet = image?.cgImage else { return nil }
        let area = storyboard.area(column: spot.column, row: spot.row)
        guard let cropped = sheet.cropping(to: area) else { return nil }
        return UIImage(cgImage: cropped)
    }
}

/// Woof Music's player icon: white, no background, with a shadow to read over the video.
struct PlayerGlyphLabelStyle: LabelStyle {
    var size: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 3)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}

/// Woof Music's PlayerSkipButtonStyle: a soft disc shows only under the finger.
struct PlayerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.12 : 0), in: .circle)
    }
}

/// UIKit gesture recognizers, because they settle tap, hold and drag on one view reliably.
struct PlayerTouchSurface: UIViewRepresentable {
    let onTap: () -> Void
    /// True when a hold starts, false when it ends. Only Shorts use it.
    var onHold: ((Bool) -> Void)?
    /// How far the finger moved sideways while holding, as a fraction of the view's width.
    var onHoldMoved: ((CGFloat) -> Void)?
    /// True for the leading half of the video.
    var onDoubleTap: ((Bool) -> Void)?
    var onDragEnded: ((CGSize) -> Void)?
    /// When false the drag is left to whatever sits behind, like the system's swipe to close.
    var isDragEnabled = true
    /// How far two fingers spread: over 1 outward, under 1 inward.
    var onPinch: ((CGFloat) -> Void)?

    private static let holdDuration = 0.35

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped))
        view.addGestureRecognizer(tap)
        if onDoubleTap != nil {
            let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.doubleTapped(_:)))
            doubleTap.numberOfTapsRequired = 2
            view.addGestureRecognizer(doubleTap)
            tap.require(toFail: doubleTap)
        }
        if onHold != nil {
            let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.held(_:)))
            hold.minimumPressDuration = Self.holdDuration
            view.addGestureRecognizer(hold)
        }
        if onDragEnded != nil {
            let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.panned(_:)))
            pan.delegate = coordinator
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
        }
        if onPinch != nil {
            view.addGestureRecognizer(UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinched(_:))))
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerTouchSurface
        private var holdStartX: CGFloat = 0

        init(parent: PlayerTouchSurface) {
            self.parent = parent
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            parent.isDragEnabled
        }

        @objc func tapped() {
            parent.onTap()
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            parent.onDoubleTap?(recognizer.location(in: view).x < view.bounds.midX)
        }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                holdStartX = recognizer.location(in: nil).x
                parent.onHold?(true)
            case .changed:
                let width = max(recognizer.view?.bounds.width ?? 1, 1)
                parent.onHoldMoved?((recognizer.location(in: nil).x - holdStartX) / width)
            case .ended, .cancelled, .failed: parent.onHold?(false)
            default: break
            }
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .ended { parent.onPinch?(recognizer.scale) }
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .ended || recognizer.state == .cancelled else { return }
            let move = recognizer.translation(in: nil)
            parent.onDragEnded?(CGSize(width: move.x, height: move.y))
        }
    }
}
