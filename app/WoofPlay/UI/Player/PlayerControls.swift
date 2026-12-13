import AVKit
import SwiftUI
import SwiftyTube

/// A moon with a ring that shrinks as the time runs out.
private struct SleepGlyph: View {
    @ObservedObject var timer: SleepTimer
    private static let ringSize: CGFloat = 32

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            Image(systemName: "moon.zzz.fill")
                .background {
                    if let endsAt = timer.endsAt, let minutes = timer.minutes {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(endsAt.timeIntervalSince(context.date) / Double(minutes * 60), 0)))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: Self.ringSize, height: Self.ringSize)
                    }
                }
        }
    }
}

struct PlayerControls: View {
    /// mpv often waits a moment for data with no visible effect, so the spinner waits longer.
    private static let spinnerDelay = Duration.milliseconds(600)

    @ObservedObject var player: MpvPlayer
    @ObservedObject var sleepTimer: SleepTimer
    let isFullscreen: Bool
    @Binding var fillsScreen: Bool

    @Environment(Router.self) private var router
    @State private var showsControls = true
    @State private var showsSleepTimer = false
    @State private var showsWatchTogether = false
    @State private var hideTask: Task<Void, Never>?
    @State private var seekHint: SeekHint?
    @State private var showsSpinner = false
    /// The other controls hide while scrubbing, so nothing covers the preview.
    @State private var isScrubbing = false
    /// Full screen's floating card. Outside full screen, the sleep timer and Watch Together open as sheets.
    @State private var panel: Panel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Panel { case upNext, sleepTimer, watchTogether }

    private func setPanel(_ shown: Panel?) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy) {
            panel = shown
            if shown != nil { showsControls = false }
        }
        if shown != nil { hideTask?.cancel() }
    }

    private func openSleepTimer() {
        if isFullscreen { setPanel(.sleepTimer) } else { showsSleepTimer = true }
    }

    /// Nothing to show yet, so the spinner appears at once.
    private var isStarting: Bool {
        !player.isVideoReady && router.loadError == nil && router.upcomingStart == nil && player.errorText == nil
    }

    /// Playing video that ran out of data, which often lasts too little to be worth a spinner.
    private var isLoading: Bool {
        player.isVideoReady && player.isBuffering
    }

    var body: some View {
        ZStack { layers }
        .environment(\.colorScheme, .dark)
        .buttonStyle(PlayerPressStyle())
        .labelStyle(PlayerGlyphLabelStyle())
        .sheet(isPresented: $showsSleepTimer) {
            SleepTimerSheet(timer: sleepTimer)
        }
        .sheet(isPresented: $showsWatchTogether) { WatchTogetherSheet() }
        .sensoryFeedback(.selection, trigger: fillsScreen)
        // Felt on each double tap, since the eyes stay on the video.
        .sensoryFeedback(.impact(weight: .light), trigger: seekHint?.id) { _, new in new != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: panel)
        .sensoryFeedback(.impact(weight: .light), trigger: isFullscreen)
        .sensoryFeedback(.selection, trigger: player.speed)
        .sensoryFeedback(.selection, trigger: router.maxHeight)
        .onChange(of: isFullscreen) { if !isFullscreen { panel = nil } }
        .accessibilityAction(named: "Up Next") { if isFullscreen { setPanel(.upNext) } }
        .onAppear(perform: scheduleHide)
        .onChange(of: player.isPaused) { scheduleHide() }
        .task(id: isLoading) { await updateSpinner() }
    }

    /// Under the controls, as on YouTube, so the cards never cover a button.
    @ViewBuilder
    private var endScreenLayer: some View {
        if !showsControls && panel == nil && !router.endScreen.isEmpty {
            EndScreenOverlay(clock: player.clock, elements: router.endScreen, aspect: player.videoAspect, fills: isFullscreen && fillsScreen)
                .transition(.opacity)
        }
    }

    /// The spinner waits a moment, so a short stall doesn't flash it.
    private func updateSpinner() async {
        guard isLoading else {
            showsSpinner = false
            return
        }
        try? await Task.sleep(for: Self.spinnerDelay)
        if !Task.isCancelled { showsSpinner = true }
    }

    @ViewBuilder
    private var layers: some View {
        touchSurface

        endScreenLayer
        if isStarting || showsSpinner {
            ProgressView().tint(.white).controlSize(.large).allowsHitTesting(false)
        }
        if showsControls {
            controls
                .transition(.opacity)
                .onDisappear { isScrubbing = false }
        }
        // Read with the size class, so it goes in the same frame the player leaves full screen.
        if let panel, isFullscreen {
            panelCard(panel)
        }
        if let seekHint {
            hintLabel(seekHint)
        }
    }

    private var touchSurface: some View {
        PlayerTouchSurface(
            onTap: {
                guard panel == nil else { return setPanel(nil) }
                withAnimation(.easeOut(duration: 0.15)) { showsControls.toggle() }
                scheduleHide()
            },
            onDoubleTap: { isLeading in
                guard let tap = PlayerGesture.doubleTap(isLeading: isLeading, isLive: player.isLiveStream, liveDelay: player.liveDelay, previous: seekHint) else { return }
                switch tap.action {
                case .goLive: player.goLive()
                case .skip(let seconds): player.skip(by: seconds)
                }
                seekHint = tap.hint
            },
            onDragEnded: { translation in
                switch PlayerGesture.dragEnd(height: translation.height, hasPanel: panel != nil) {
                case .openUpNext: setPanel(.upNext)
                case .closePanel: setPanel(nil)
                case .exitFullscreen: Orientation.setFullscreen(false)
                case nil: break
                }
            },
            isDragEnabled: isFullscreen,
            onPinch: { scale in
                if let fills = PlayerGesture.fillsScreen(afterPinch: scale, isFullscreen: isFullscreen) { fillsScreen = fills }
            }
        )
        .ignoresSafeArea(edges: isFullscreen ? .all : [])
    }

    /// Full screen's floating card, over the dimmed video.
    @ViewBuilder
    private func panelCard(_ panel: Panel) -> some View {
        Color.black.opacity(0.4)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .transition(.opacity)
        Group {
            switch panel {
            case .upNext: UpNextPanel { setPanel(nil) }
            case .sleepTimer: SleepTimerPanel(timer: sleepTimer) { setPanel(nil) }
            case .watchTogether: WatchTogetherPanel { setPanel(nil) }
            }
        }
            .padding(.horizontal, Layout.cardSpacing)
            .padding(.top, Layout.rowSpacing)
            .padding(.bottom, Layout.rowSpacing)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    /// The double tap's arrow and seconds.
    private func hintLabel(_ seekHint: SeekHint) -> some View {
        VStack(spacing: Layout.cardSpacing) {
            Image(systemName: seekHint.goesLive ? "forward.end.fill" : seekHint.isLeading ? "gobackward.10" : "goforward.10")
                .font(.system(size: 28, weight: .semibold))
            if seekHint.goesLive {
                Text("Live")
                    .font(.subheadline.weight(.bold))
            } else if seekHint.seconds > PlayerGesture.skipSeconds {
                Text("\(seekHint.isLeading ? "−" : "+")\(seekHint.seconds)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
        }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 3)
            .frame(maxWidth: .infinity, alignment: seekHint.isLeading ? .leading : .trailing)
            .padding(.horizontal, 40)
            .allowsHitTesting(false)
            .id(seekHint.id)
            .task(id: seekHint.id) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self.seekHint = nil
            }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            topButtons
                .opacity(isScrubbing ? 0 : 1)
            Spacer(minLength: 0)
            PlayerProgress(clock: player.clock, player: player, duration: player.duration, isFullscreen: isFullscreen, storyboard: router.storyboard, chapters: router.details?.chapters ?? [], segments: router.usesSponsorBlock ? router.sponsorSegments : []) { scrubbing in
                withAnimation(.easeOut(duration: 0.15)) { isScrubbing = scrubbing }
                if scrubbing {
                    hideTask?.cancel()
                } else {
                    scheduleHide()
                }
            }
        }
        // Centred on the whole video, not on the space between the top buttons and the bar.
        .overlay {
            if !isStarting, !showsSpinner, !isScrubbing {
                playPauseButton
            }
        }
        .padding(.horizontal, Layout.cardSpacing)
        .background(alignment: .top) {
            if !isFullscreen, !isScrubbing {
                closeHandle
            }
        }
        .background { controlsShade }
    }

    private var topButtons: some View {
        HStack(spacing: 0) {
            Spacer()
            if sleepTimer.isActive {
                Button {
                    openSleepTimer()
                } label: {
                    Label {
                        Text("Sleep Timer")
                    } icon: {
                        SleepGlyph(timer: sleepTimer)
                    }
                }
            }
            if player.speed != 1 {
                speedMenu
            }
            optionsMenu
        }
    }

    private var playPauseButton: some View {
        Button {
            player.togglePause()
        } label: {
            Label {
                Text(player.isPaused ? "Play" : "Pause")
            } icon: {
                PlayPauseGlyph(isPaused: player.isPaused, size: 34)
            }
        }
        .labelStyle(PlayerGlyphLabelStyle(size: 34))
        .sensoryFeedback(.impact(weight: .medium), trigger: player.isPaused)
    }

    private var controlsShade: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.35), location: 0),
            .init(color: .clear, location: 0.3),
            .init(color: .clear, location: 0.7),
            .init(color: .black.opacity(0.35), location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .allowsHitTesting(false)
        .ignoresSafeArea(edges: isFullscreen ? .all : [])
    }

    /// Woof Music's player handle, on the video. It stays behind the buttons in the same row.
    private var closeHandle: some View {
        Button {
            router.isExpanded = false
        } label: {
            Capsule()
                .fill(.white.opacity(0.3))
                .frame(width: 36, height: 5)
                .frame(width: 80, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Video")
    }

    /// Woof Music's speed chip: accent filled away from 1x.
    private var speedMenu: some View {
        Menu {
            speedPicker
        } label: {
            HStack(spacing: 3) {
                SpeedGauge(speed: player.speed)
                Text(player.speed.speedText)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
            }
                .foregroundStyle(.white)
                .padding(.horizontal, Layout.chipSpacing)
                .padding(.vertical, 3)
                .background { Capsule().fill(.tint) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Playback speed, \(player.speed.speedText)")
    }

    private var speedPicker: some View {
        Picker("Speed", selection: Binding(get: { player.speed }, set: { speed in
            player.setSpeed(speed)
        })) {
            ForEach(Router.speeds, id: \.self) { speed in
                Text(speed == 1 ? "Normal" : speed.speedText).tag(speed)
            }
        }
    }

    @ViewBuilder
    private var captionsMenu: some View {
        if !router.captions.isEmpty {
            Menu {
                CaptionChoices(tracks: router.captions, selected: router.selectedCaption) { router.selectCaption($0) }
            } label: {
                Label("Captions", systemImage: router.selectedCaption == nil ? "captions.bubble" : "captions.bubble.fill")
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            captionsMenu
            audioTrackMenu
            Picker("Quality", systemImage: "sparkles.tv", selection: Binding(get: { router.maxHeight }, set: { height in
                router.changeQuality(to: height)
            })) {
                ForEach(Router.qualities, id: \.self) { Text("\($0)p").tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Speed", systemImage: player.speed.gaugeSymbol, selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(Router.speeds, id: \.self) { speed in
                    Text(speed == 1 ? "Normal" : speed.speedText).tag(speed)
                }
            }
            .pickerStyle(.menu)
            sessionButtons
            if let summary = router.streamSummary {
                Section(summary) {}
            }
        } label: {
            // The Shorts player's mark, in the accent color.
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.tint)
                .shadow(color: .black.opacity(0.5), radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("More")
        // Hiding the controls would take the open menu with them.
        .simultaneousGesture(TapGesture().onEnded { hideTask?.cancel() })
    }

    @ViewBuilder
    private var audioTrackMenu: some View {
        if router.audioTracks.count > 1 {
            Menu("Audio Track", systemImage: "waveform") {
                ForEach(router.audioTracks) { track in
                    Button {
                        router.selectAudioTrack(track)
                    } label: {
                        if router.selectedAudioTrack == track.id {
                            Label(track.name, systemImage: "checkmark")
                        } else {
                            Text(track.name)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sessionButtons: some View {
        // The TV only plays YouTube.
        let isTwitch = router.current?.isTwitch == true
        if let screen = TVLink.shared.screen, !isTwitch {
            Button("Play on \(screen.name)", systemImage: "tv") { router.playOnTV() }
        }
        Button(sleepTimer.isActive ? "Sleep Timer · On" : "Sleep Timer…", systemImage: sleepTimer.isActive ? "moon.zzz.fill" : "moon.zzz") {
            openSleepTimer()
        }
        Button(WatchTogether.shared.roomCode.map { "Watch Together · \($0)" } ?? "Watch Together…", systemImage: "person.2.wave.2") {
            if isFullscreen { setPanel(.watchTogether) } else { showsWatchTogether = true }
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard !player.isPaused else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsControls = false }
        }
    }
}

/// Full screen's Up Next: the related videos in a row that scrolls sideways, floating like Woof Music's queue.
private struct UpNextPanel: View {
    let onClose: () -> Void
    @Environment(Router.self) private var router
    @State private var showsPlaylist = false

    private static let cardWidth = Layout.videoMedium
    private static let labelWidth: CGFloat = 112

    /// What's left of the playlist, in order. Its next episode comes first in the row.
    private var playlist: [YouTubeVideo] { router.queue }

    /// YouTube's suggestions, without what the playlist already lines up.
    private var videos: [YouTubeVideo] {
        let inPlaylist = Set(playlist.map(\.videoId))
        return (router.details?.related ?? []).filter { !$0.isShort && !inPlaylist.contains($0.videoId) }
    }

    var body: some View {
        PlayerPanel(title: "Up Next", onClose: onClose) {
            autoplayPill
        } content: {
            if videos.isEmpty && playlist.isEmpty {
                Text("Nothing to suggest yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Layout.rowSpacing) {
                        playlistCards
                        if !playlist.isEmpty && !videos.isEmpty { suggestionsLabel }
                        ForEach(videos, id: \.videoId) { video in
                            Button {
                                router.play(video, expand: false)
                                onClose()
                            } label: {
                                card(video)
                            }
                            .buttonStyle(ZoomPressStyle())
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)
                    .markRoom()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                // A sideways scroll view would otherwise take all the height it's offered.
                .fixedSize(horizontal: false, vertical: true)
                .takesBackMarkRoom()
                .padding(.top, Layout.chipSpacing)
                .padding(.bottom, 16)
            }
        }
    }

    /// The playlist's next video, and the rest of it once opened.
    @ViewBuilder
    private var playlistCards: some View {
        if let next = playlist.first {
            playlistButton(next)
            if playlist.count > 1 {
                playlistToggle
                if showsPlaylist {
                    ForEach(playlist.dropFirst(), id: \.videoId) { playlistButton($0) }
                }
            }
        }
    }

    private func playlistButton(_ video: YouTubeVideo) -> some View {
        Button {
            router.playFromQueue(video)
            onClose()
        } label: {
            card(video)
        }
        .buttonStyle(ZoomPressStyle())
    }

    /// Opens the rest of the playlist between its next episode and YouTube's suggestions.
    private var playlistToggle: some View {
        Button {
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy) { showsPlaylist.toggle() }
        } label: {
            Image(systemName: showsPlaylist ? "chevron.left" : "chevron.right")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: Self.cardWidth / Layout.videoAspect)
                .background(.white.opacity(0.12), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(ZoomPressStyle())
        .accessibilityLabel(showsPlaylist ? "Hide Playlist" : "Show \(playlist.count - 1) More from \(router.playlistTitle ?? "the Queue")")
    }

    /// Where the playlist ends and YouTube's suggestions start.
    private var suggestionsLabel: some View {
        VStack(spacing: Layout.cardSpacing) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.tint)
            Text("Suggested")
                .font(.subheadline.weight(.bold))
            Text(router.playlistTitle == nil ? "After the queue" : "After the playlist")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(width: Self.labelWidth)
        .frame(minHeight: Self.cardWidth / Layout.videoAspect)
        .padding(.horizontal, Layout.chipSpacing)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Woof Music's queue pills: brighter when on.
    private var autoplayPill: some View {
        Button {
            router.autoplay.toggle()
        } label: {
            Label("Autoplay", systemImage: "play.square.stack")
                // The player's own label style shows only the icon.
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.white.opacity(router.autoplay ? 0.15 : 0.07), in: .capsule)
                .foregroundStyle(.white.opacity(router.autoplay ? 1 : 0.6))
                .frame(height: 44)
                .contentShape(.capsule)
        }
        .buttonStyle(ZoomPressStyle())
        .sensoryFeedback(.selection, trigger: router.autoplay)
        .accessibilityValue(router.autoplay ? "On" : "Off")
    }

    private func card(_ video: YouTubeVideo) -> some View {
        let hasAvatar = video.channelAvatarURL != nil
        let inset = hasAvatar ? CoverNotch.textInset : Layout.chipSpacing
        let status = VideoStatus(video: video, extras: VideoExtras())
        return VStack(alignment: .leading, spacing: 0) {
            VideoCover(video: video, maxPixels: 600)
                .aspectRatio(Layout.videoAspect, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 0) {
                        CoverTitle(video: video, font: .caption.weight(.semibold), leading: inset)
                        Spacer(minLength: 0)
                        VideoBadge(video: video, extras: VideoExtras(), isCompact: true)
                    }
                }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .notched(isOn: hasAvatar)
                .coverMarks(video.videoId, status: status, isCompact: true, hasPicture: hasAvatar)
                .notchAvatar {
                    if hasAvatar {
                        Avatar(url: video.channelAvatarURL, size: CoverNotch.size)
                            .statusSticker(status, tilt: StickerLabel.mixedTilt(for: video.videoId))
                    }
                }
            Text(video.channelTitle ?? "")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // The picture's lower half reaches below the cover, so every card keeps room for it.
                .frame(minHeight: CoverNotch.radius, alignment: .top)
                .padding(.leading, inset)
                .padding(.top, Layout.cardSpacing)
        }
        .frame(width: Self.cardWidth)
    }
}

/// Full screen's sleep timer: the wheel with its buttons beside it, so it fits the landscape height.
private struct SleepTimerPanel: View {
    @ObservedObject var timer: SleepTimer
    let onClose: () -> Void

    var body: some View {
        PlayerPanel(title: "Sleep Timer", onClose: onClose) {
            EmptyView()
        } content: {
            SleepTimerControls(timer: timer, isWide: true, onDone: onClose)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: 560)
    }
}

/// Full screen's Watch Together: the same list as the sheet, on the panel's glass.
private struct WatchTogetherPanel: View {
    let onClose: () -> Void

    var body: some View {
        PlayerPanel(title: "Watch Together", onClose: onClose) {
            EmptyView()
        } content: {
            WatchTogetherView()
                .scrollContentBackground(.hidden)
                .padding(.bottom, Layout.chipSpacing)
        }
        .frame(maxWidth: 560)
    }
}

/// Full screen's floating glass card, shared by Up Next, the sleep timer and Watch Together. A swipe down closes it.
private struct PlayerPanel<Accessory: View, Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    private static var radius: CGFloat { 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Layout.chipSpacing) {
                Text(title)
                    .font(.title2.bold())
                Spacer(minLength: 0)
                accessory
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .accessibilityLabel("Close \(title)")
            }
            .padding(.leading, 20)
            .padding(.trailing, Layout.cardSpacing)
            .padding(.top, Layout.cardSpacing)
            content
        }
        .foregroundStyle(.white)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius))
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
            if value.translation.height > 60, abs(value.translation.height) > abs(value.translation.width) { onClose() }
        })
        .accessibilityAction(.escape, onClose)
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

struct PlaybackFailure: View {
    @ObservedObject var player: MpvPlayer
    @Environment(Router.self) private var router

    var body: some View {
        if router.isMembersOnly, let video = router.current {
            membersOnly(video)
        } else if let start = router.upcomingStart {
            UpcomingCountdown(start: start)
        } else if let failure = router.loadError ?? player.errorText {
            VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                if let video = router.current {
                    Button("Try Again") { router.play(video) }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    /// Joining happens on YouTube, so the button opens the video there.
    private func membersOnly(_ video: YouTubeVideo) -> some View {
        VStack(spacing: Layout.chipSpacing) {
            Image(systemName: "star.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Members Only")
                .font(.headline)
            Text("Only members of \(router.details?.channelTitle ?? video.channelTitle ?? "this channel") can watch this video. You can join on YouTube.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let url = URL(string: "https://www.youtube.com/watch?v=\(video.videoId)") {
                Link("Open in YouTube", destination: url)
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Layout.rowSpacing)
        .materialCard()
    }
}

/// A premiere or live stream that hasn't started, in the Members Only card's style.
/// The timer counts on its own; Router starts playback when the stream goes live.
private struct UpcomingCountdown: View {
    let start: Date

    var body: some View {
        // Once a minute is enough to switch from the countdown to "Starting soon"; the timer text ticks by itself.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let hasStarted = start <= context.date
            VStack(spacing: Layout.chipSpacing) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(hasStarted ? "Starting soon" : "Starts in")
                    .font(.headline)
                if !hasStarted {
                    Text(timerInterval: context.date...start, countsDown: true)
                        .font(.system(size: 40, weight: .semibold))
                        .monospacedDigit()
                }
                Text(hasStarted
                     ? "It plays here as soon as the channel goes live."
                     : start.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(Layout.rowSpacing)
            .materialCard()
            .accessibilityElement(children: .combine)
        }
    }
}
