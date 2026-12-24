import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import SwiftyTube

struct ChannelRoute: Identifiable {
    let id: String
}

/// A channel opened as a real page, pushed in the tab it was opened from.
struct ChannelPageRoute: Hashable, Identifiable {
    let id: String
    let tab: AppTab
}

struct HashtagRoute: Identifiable {
    let tag: String
    var id: String { tag }
}

struct ShortsRoute: Identifiable {
    let model: ShortsModel
    var id: ObjectIdentifier { ObjectIdentifier(model) }
}

/// The video being watched. It lives above the tabs, so playback continues
/// while the user browses with the mini player.
@MainActor
@Observable
final class Router {
    private(set) var current: YouTubeVideo?
    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            Orientation.videoPageChanged(isOpen: isExpanded)
            videoStartedMoving(player, isOpening: isExpanded)
        }
    }
    /// True from when the video page has appeared until its closing animation ends.
    /// It decides which view holds the one video layer.
    var isWatchPageOnScreen = false {
        didSet { if !isWatchPageOnScreen { finishVideoMove(after: Self.layerSettleTime) } }
    }
    /// What the video page or the Short grows out of: the tapped cover, then the floating card.
    private(set) var zoomSource = PlayerOverlay.zoomSource
    /// The zoom draws the video layer black, so this still stands in on both the page and the card.
    private(set) var isVideoMoving = false
    private(set) var stillFrame: UIImage?
    private var moveTask: Task<Void, Never>?
    private var frameTask: Task<Void, Never>?
    private static let stillWidth: CGFloat = 720
    /// About 30 pictures a second while the video moves.
    private static let movingFrameInterval = Duration.milliseconds(33)
    private static let zoomTime = Duration.milliseconds(700)
    private static let layerSettleTime = Duration.milliseconds(150)
    private(set) var queue: [YouTubeVideo] = []
    var channelRoute: ChannelRoute?
    var channelPage: ChannelPageRoute?
    var pendingLink: YouTubeLink?
    @ObservationIgnored private var shortCheck: Task<Void, Never>?
    /// YouTube's longest Short, in seconds. Anything longer opens without asking.
    private static let longestShort = 180
    var selectedTab = AppSettings.savedStartTab
    /// The open Shorts page. With `shortsModel` set and this nil, the Short is in the floating card.
    var shortsRoute: ShortsRoute? {
        didSet {
            guard (shortsRoute == nil) != (oldValue == nil) else { return }
            Orientation.uprightPageChanged(isOpen: shortsRoute != nil)
        }
    }
    var hashtagRoute: HashtagRoute?
    private(set) var shortsModel: ShortsModel?
    /// Like `isWatchPageOnScreen`, for the Shorts player's layer.
    var isShortsPageOnScreen = false {
        didSet { if !isShortsPageOnScreen { finishVideoMove(after: Self.layerSettleTime) } }
    }
    /// The playlist the queue came from.
    private(set) var playlistTitle: String?
    /// Confirms that a shared magnet link started downloading.
    var torrentNotice: String?
    /// The pasted link while the torrent pop-up is open; nil when it's closed.
    var torrentLink: String?
    /// How long an alert takes to close before the next one can show.
    static let alertCloseTime = Duration.milliseconds(400)
    var actionMessage: String? {
        didSet {
            if let actionMessage { FileLog.shared.append("action", "WARNING", actionMessage) }
        }
    }
    private(set) var details: WatchDetails?
    private(set) var streamSummary: String?
    private(set) var loadError: String?
    /// When the premiere or live stream being opened starts. The player counts down to it.
    private(set) var upcomingStart: Date?
    private(set) var isMembersOnly = false
    private(set) var captions: [YouTubeCaptionTrack] = []
    private(set) var selectedCaption: String?
    private(set) var captionCues: [CaptionCue] = []
    var maxHeight: Int {
        didSet { UserDefaults.standard.set(maxHeight, forKey: Self.maxHeightKey) }
    }
    var allowsPictureInPicture: Bool {
        didSet {
            UserDefaults.standard.set(allowsPictureInPicture, forKey: Self.pictureInPictureKey)
            updateAutomaticWindow()
        }
    }
    var autoplay: Bool {
        didSet { UserDefaults.standard.set(autoplay, forKey: Self.autoplayKey) }
    }
    var usesSponsorBlock: Bool {
        didSet { UserDefaults.standard.set(usesSponsorBlock, forKey: Self.usesSponsorBlockKey) }
    }
    /// YouTube's evened-out copy of the audio, where the video has one. It applies from the next video.
    var stableVolume: Bool {
        didSet {
            UserDefaults.standard.set(stableVolume, forKey: Self.stableVolumeKey)
            Task { await StreamLoader.forgetAll() }
        }
    }
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var selectedAudioTrack: String?
    private(set) var storyboard: Storyboard?
    private(set) var endScreen: [EndScreenElement] = []
    /// The details request failed, as it does for a download with no connection.
    private(set) var detailsUnavailable = false

    let player = MpvPlayer()
    @ObservationIgnored private(set) lazy var pictureInPicture: PictureInPicture = makeWindow(for: player) { [weak self] in self?.isExpanded = true }
    /// The window for Shorts only opens by itself, when the app leaves the screen.
    @ObservationIgnored private lazy var shortsPictureInPicture: PictureInPicture = makeWindow(for: shortsPlayer) { [weak self] in self?.expandShorts() }
    /// Created on the first Short, and kept because mpv isn't torn down.
    @ObservationIgnored private(set) lazy var shortsPlayer: MpvPlayer = {
        let player = MpvPlayer()
        player.setProperty("loop-file", "inf")
        return player
    }()
    @ObservationIgnored private(set) lazy var sleepTimer = SleepTimer { [weak self] in self?.activePlayer.setPaused(true) }
    static let qualities = [2160, 1440, 1080, 720, 480, 360]
    static let speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    private static let maxHeightKey = "maxHeight"
    private static let autoplayKey = "autoplay"
    /// mpv starts in about half a second, so a longer wait for the account would be most of the delay.
    /// A later answer still moves the video.
    private static let handoffWaitSteps = 10
    private static let handoffLateSteps = 150
    private static let handoffUntouched = 15.0
    private static let pictureInPictureKey = "allowsPictureInPicture"
    private static let usesSponsorBlockKey = "skipsSponsors"
    private static let stableVolumeKey = "stableVolume"
    private static let captionLanguageKey = "captionLanguage"
    private var loadTask: Task<Void, Never>?
    private var didCreateShortsWindow = false
    /// Reading `shortsPlayer` creates it, so settings check this first.
    private var wasInBackground = false
    private var watchReporter: WatchReporter?
    @ObservationIgnored private var watchTimer: WatchTimer?
    private(set) var isLive = false {
        didSet { player.isLiveStream = isLive }
    }
    private(set) var liveChatToken: String?
    /// The local playlist server of the Twitch stream playing, which also says when an ad is on.
    private(set) var twitchStream: TwitchStream?
    private var nowPlayingSubscriptions: [Any] = []
    /// The open Shorts page's player and swipes, which the Lock Screen follows instead of the video.
    @ObservationIgnored private var shortsNowPlaying: [Any] = []
    /// The Lock Screen picture of what's playing, kept so each update doesn't load it again.
    @ObservationIgnored private var nowPlayingArtwork: (address: String, art: MPMediaItemArtwork)?
    @ObservationIgnored private var artworkLoading: String?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    /// Enough for the Lock Screen's largest picture.
    private static let artworkPixels = 600
    private(set) var sponsorSegments: [SponsorSegment] = []
    /// The segment playing now whose setting is to show a button.
    private(set) var offeredSegment: SponsorSegment?
    private(set) var skippedSegments: Set<String> = []
    private var currentStream: LoadedStream?
    private var playlistModel: FeedModel?
    /// The playlist's videos the queue already took in. The queue can be reordered, so its last one says nothing.
    private var linedUp: Set<String> = []
    /// What the current video was started from, for downloading its neighbours.
    var playlistVideos: [YouTubeVideo] { playlistModel?.videos ?? [] }
    private var backgroundTask: Task<Void, Never>?
    /// Long enough for iOS to open the window by itself when the app leaves the screen.
    private static let windowStartDelay = Duration.seconds(1)
    /// Fewer videos than this left in the queue fetches the playlist's next page.
    private static let playlistRefill = 5
    /// How often to ask again once the start time has passed, because streams often go live a few minutes late.
    private static let upcomingRetry = Duration.seconds(30)

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.integer(forKey: Self.maxHeightKey)
        maxHeight = saved > 0 ? saved : 1080
        autoplay = defaults.object(forKey: Self.autoplayKey) as? Bool ?? true
        allowsPictureInPicture = defaults.object(forKey: Self.pictureInPictureKey) as? Bool ?? true
        usesSponsorBlock = defaults.bool(forKey: Self.usesSponsorBlockKey)
        stableVolume = defaults.bool(forKey: Self.stableVolumeKey)
        setUpRemoteCommands()
        player.onEnded = { [weak self] in self?.playNextAfterEnd() }
        // Also resumes torrents left unfinished at the last launch.
        TorrentStore.shared.onProblem = { [weak self] in self?.actionMessage = $0 }
    }

    /// For a tap on a video. History and other lists can show a Short as a normal video, so YouTube is asked first.
    func openVideo(_ video: YouTubeVideo) {
        shortCheck?.cancel()
        guard !video.isShort, !video.isLive, current?.videoId != video.videoId,
              video.durationSeconds ?? 0 <= Self.longestShort,
              DownloadStore.shared.stream(videoId: video.videoId) == nil else {
            play(video)
            return
        }
        shortCheck = Task {
            let isShort = await YouTubeAPI.isShort(videoId: video.videoId)
            guard !Task.isCancelled else { return }
            var checked = video
            checked.isShort = isShort
            play(checked)
        }
    }

    /// `time` starts it somewhere else than where it was left, as a clip does.
    func play(_ video: YouTubeVideo, expand: Bool = true, at time: Double? = nil) {
        shortCheck?.cancel()
        if video.isShort {
            openShorts([video], start: video)
            return
        }
        // The video already playing only comes back into view, unless it failed or finished.
        if video.videoId == current?.videoId, loadError == nil, !player.hasEnded {
            showWatchPage(of: video, expand: expand)
            return
        }
        closeShorts()
        let isTwitch = video.isTwitch
        if !isTwitch {
            SeenVideos.mark(video.videoId)
            WatchedChannels.mark(video.channelId)
        }
        current = video
        liveChatToken = nil
        showWatchPage(of: video, expand: expand)
        updateAutomaticWindow()
        clearVideoState()
        player.expectedDuration = Double(video.durationSeconds ?? 0)
        player.prepareForNewVideo()
        // The frame taken above belongs to the previous video.
        stillFrame = nil
        startStream(videoId: video.videoId, start: time ?? WatchPositions.start(for: video), isNewPlayback: true)
        player.isLiveStream = video.isLive
        // Twitch has no YouTube details, comments or SponsorBlock segments.
        guard !isTwitch else { return }
        Task { await loadDetails(videoId: video.videoId) }
        loadSponsorSegments(for: video)
    }

    /// Closes the pages over the video, and opens it full size when `expand`.
    private func showWatchPage(of video: YouTubeVideo, expand: Bool) {
        channelRoute = nil
        hashtagRoute = nil
        if expand {
            if !isExpanded { zoomSource = video.videoId }
            isExpanded = true
        }
    }

    /// Forgets what belonged to the previous video.
    private func clearVideoState() {
        details = nil
        detailsUnavailable = false
        audioTracks = []
        selectedAudioTrack = nil
        storyboard = nil
        endScreen = []
        selectedCaption = nil
        captionCues = []
        sponsorSegments = []
        offeredSegment = nil
        skippedSegments = []
    }

    private func loadSponsorSegments(for video: YouTubeVideo) {
        guard usesSponsorBlock, !SearchSettings.isIncognito else { return }
        Task {
            let segments = await SponsorBlock.segments(videoId: video.videoId)
            if current?.videoId == video.videoId { sponsorSegments = segments }
        }
    }

    /// Plays the first video and queues the rest.
    func playAll(_ videos: [YouTubeVideo], shuffled: Bool = false) {
        let playable = videos.filter { !$0.isShort }
        let ordered = shuffled ? playable.shuffled() : playable
        guard let first = ordered.first else { return }
        play(first)
        queue = Array(ordered.dropFirst())
        playlistTitle = nil
        playlistModel = nil
    }

    /// Plays a video from a playlist page, then the ones after it in order.
    func playPlaylist(_ video: YouTubeVideo, title: String, model: FeedModel) {
        let videos = model.videos.filter { !$0.isShort }
        play(video)
        queue = Array(videos.drop { $0.videoId != video.videoId }.dropFirst())
        linedUp = Set(videos.map(\.videoId))
        playlistTitle = title
        playlistModel = model
        refillQueue()
    }

    /// Jumps ahead in the queue. The videos before it are skipped.
    func playFromQueue(_ video: YouTubeVideo) {
        queue = Array(queue.drop { $0.videoId != video.videoId }.dropFirst())
        play(video)
        refillQueue()
    }

    private func refillQueue() {
        guard queue.count < Self.playlistRefill, let model = playlistModel else { return }
        Task {
            if model.hasMore, let last = model.items.last { await model.loadMore(after: last) }
            guard playlistModel === model else { return }
            // Also takes in the pages the playlist screen loaded.
            queue += model.videos.filter { !$0.isShort && linedUp.insert($0.videoId).inserted }
        }
    }

    func moveInQueue(from source: IndexSet, to destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
    }

    func openShorts(_ videos: [YouTubeVideo], start: YouTubeVideo) {
        if shortsModel?.currentId == start.videoId {
            channelRoute = nil
            hashtagRoute = nil
            if shortsRoute == nil { expandShorts() }
            return
        }
        close()
        channelRoute = nil
        hashtagRoute = nil
        let model = ShortsModel(shorts: videos, startId: start.videoId, player: shortsPlayer)
        shortsModel = model
        let update: (Any) -> Void = { [weak self] _ in self?.updateNowPlaying() }
        // These fire just before the value changes, so the update waits for the next turn.
        shortsNowPlaying = [
            model.$currentId.receive(on: DispatchQueue.main).sink(receiveValue: update),
            model.player.$duration.receive(on: DispatchQueue.main).sink(receiveValue: update),
            model.player.$isPaused.receive(on: DispatchQueue.main).sink(receiveValue: update)
        ]
        zoomSource = start.videoId
        videoStartedMoving(shortsPlayer, isOpening: true)
        stillFrame = nil
        shortsRoute = ShortsRoute(model: model)
        updateAutomaticWindow()
    }

    /// The Short keeps playing in the floating card.
    func minimizeShorts() {
        if shortsRoute != nil { videoStartedMoving(shortsPlayer, isOpening: false) }
        shortsRoute = nil
    }

    func expandShorts() {
        videoStartedMoving(shortsPlayer, isOpening: true)
        shortsRoute = shortsModel.map { ShortsRoute(model: $0) }
    }

    private func makeWindow(for player: MpvPlayer, onRestore: @escaping () -> Void) -> PictureInPicture {
        let window = PictureInPicture(player: player)
        window.onFailure = { [weak self] message in self?.actionMessage = message }
        window.onRestore = onRestore
        return window
    }

    private func videoStartedMoving(_ moving: MpvPlayer, isOpening: Bool) {
        moveTask?.cancel()
        stillFrame = moving.currentFrame(width: Self.stillWidth)
        isVideoMoving = true
        // The stand-in follows the video, so the picture keeps playing through the zoom.
        frameTask?.cancel()
        frameTask = Task {
            while isVideoMoving, !Task.isCancelled {
                try? await Task.sleep(for: Self.movingFrameInterval)
                guard isVideoMoving, !moving.isPaused, let frame = moving.currentFrame(width: Self.stillWidth) else { continue }
                stillFrame = frame
            }
        }
        // A closing page says when it's gone. An opening one doesn't say when its zoom ends.
        if isOpening { finishVideoMove(after: Self.zoomTime) }
    }

    private func finishVideoMove(after delay: Duration) {
        moveTask?.cancel()
        moveTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            isVideoMoving = false
            stillFrame = nil
            zoomSource = PlayerOverlay.zoomSource
        }
    }

    func closeShorts() {
        shortsRoute = nil
        guard let model = shortsModel else { return }
        shortsPictureInPicture.stop()
        model.cancel()
        model.player.stop()
        shortsModel = nil
        shortsNowPlaying = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        updateAutomaticWindow()
    }

    private func updateAutomaticWindow() {
        // The one losing the right goes first, because iOS allows one at a time.
        if shortsModel == nil {
            if didCreateShortsWindow { shortsPictureInPicture.startsAutomatically = false }
            pictureInPicture.startsAutomatically = allowsPictureInPicture && current != nil
        } else {
            pictureInPicture.startsAutomatically = false
            didCreateShortsWindow = true
            shortsPictureInPicture.startsAutomatically = allowsPictureInPicture
        }
    }

    /// iOS takes the video decoder away in the background unless the window is open.
    func sceneChanged(isBackground: Bool) {
        backgroundTask?.cancel()
        if isBackground {
            wasInBackground = true
            SeenVideos.save()
            watchTimer?.save()
            shortsModel?.saveWatch()
        }
        let shorts = shortsModel == nil ? nil : shortsPictureInPicture
        guard isBackground else {
            player.setVideoEnabled(true)
            shortsModel?.player.setVideoEnabled(true)
            return
        }
        backgroundTask = Task {
            try? await Task.sleep(for: Self.windowStartDelay)
            guard !Task.isCancelled else { return }
            if !pictureInPicture.isActive { player.setVideoEnabled(false) }
            if shorts?.isActive == false { shortsModel?.player.setVideoEnabled(false) }
        }
    }

    /// Coming back to the app takes the video back from the floating window.
    func sceneBecameActive() {
        guard wasInBackground else { return }
        wasInBackground = false
        if pictureInPicture.isActive {
            pictureInPicture.stop()
            isExpanded = true
        } else if didCreateShortsWindow, shortsPictureInPicture.isActive {
            shortsPictureInPicture.stop()
            expandShorts()
        }
    }

    func playNext(_ video: YouTubeVideo) {
        playNext([video])
    }

    /// In this order, right after the video playing.
    func playNext(_ videos: [YouTubeVideo]) {
        var videos = videos[...]
        if current == nil, let first = videos.popFirst() { play(first, expand: false) }
        queue.insert(contentsOf: videos, at: 0)
    }

    func addToQueue(_ video: YouTubeVideo) {
        if current == nil {
            play(video, expand: false)
        } else {
            queue.append(video)
        }
    }

    /// A link from another app. Opening the app with no address is not an error.
    func receive(_ url: URL) {
        if url.scheme == "magnet" || (url.scheme == "woofplay" && url.host == "magnet") {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
            startTorrent("magnet:?" + query)
        } else if let link = YouTubeLink(url: url) {
            pendingLink = link
        } else if url.host?.isEmpty == false || !url.path.isEmpty {
            actionMessage = "WoofPlay can't open this link."
        }
    }

    /// A magnet link shared from another app or pasted in the torrent pop-up.
    func startTorrent(_ link: String) {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.lowercased().hasPrefix("magnet:"), let magnet = URL(string: link) else {
            actionMessage = "Paste a magnet link: it starts with “magnet:?”."
            return
        }
        if let problem = TorrentStore.shared.add(magnet) {
            actionMessage = problem
        } else {
            torrentNotice = "The download continues while WoofPlay is open. Follow it in Library › Downloads."
        }
    }

    /// A time in this video seeks and plays, other YouTube links open here, and the rest go to Safari.
    func openDescriptionLink(_ url: URL, onSeek: () -> Void = {}) -> OpenURLAction.Result {
        guard let link = YouTubeLink(url: url) else { return .systemAction }
        if case .video(let id) = link, id == current?.videoId,
           let time = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value,
           let seconds = Double(time.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) {
            player.seek(to: seconds)
            player.setPaused(false)
            onSeek()
        } else {
            open(link)
        }
        return .handled
    }

    /// The phone pauses, so the sound doesn't play twice.
    func playOnTV() {
        guard let videoId = current?.videoId, current?.isTwitch == false else { return }
        let time = player.time
        run {
            try await TVLink.shared.play(videoId: videoId, at: time)
            self.player.setPaused(true)
        }
    }

    func open(_ link: YouTubeLink) {
        switch link {
        case .video(let id):
            openVideo(YouTubeVideo(videoId: id, title: ""))
        case .short(let id):
            play(YouTubeVideo(videoId: id, title: "", thumbnailURL: "https://i.ytimg.com/vi/\(id)/frame0.jpg", isShort: true))
        case .channel(let id):
            openChannelPage(id)
        case .channelPath(let path):
            run {
                let id = try await YouTubeAPI.channelId(at: path)
                self.openChannelPage(id)
            }
        case .hashtag(let tag):
            channelRoute = nil
            hashtagRoute = HashtagRoute(tag: tag)
        case .clip(let id):
            run {
                let clip = try await YouTubeAPI.clip(id)
                self.play(YouTubeVideo(videoId: clip.videoId, title: ""), at: clip.start)
            }
        }
    }

    /// A sheet, for a channel among many, as on the Home feed.
    func openChannel(_ channelId: String) {
        hashtagRoute = nil
        channelRoute = ChannelRoute(id: channelId)
    }

    /// The whole page, when the channel is what the person is looking at.
    /// The video carries on in the floating card.
    func openChannelPage(_ channelId: String) {
        channelRoute = nil
        hashtagRoute = nil
        isExpanded = false
        shortsRoute = nil
        channelPage = ChannelPageRoute(id: channelId, tab: selectedTab)
    }

    /// Runs a menu action. The haptic confirms it, and a failure shows as an alert.
    func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch is CancellationError {
                // The person cancelled it, so there's nothing to report.
            } catch {
                actionMessage = error.localizedDescription
            }
        }
    }

    func changeQuality(to height: Int) {
        maxHeight = height
        guard let current else { return }
        startStream(videoId: current.videoId, start: isLive ? 0 : player.time, isNewPlayback: false)
    }

    func close() {
        loadTask?.cancel()
        closeShorts()
        pictureInPicture.stop()
        current = nil
        updateAutomaticWindow()
        queue = []
        playlistTitle = nil
        playlistModel = nil
        isExpanded = false
        watchReporter?.finish()
        watchReporter = nil
        watchTimer?.save()
        watchTimer = nil
        twitchStream?.stop()
        twitchStream = nil
        player.stop()
        sleepTimer.cancel()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func selectCaption(_ track: YouTubeCaptionTrack?) {
        selectedCaption = track?.languageCode
        captionCues = []
        UserDefaults.standard.set(track?.languageCode, forKey: Self.captionLanguageKey)
        guard let track else { return }
        let videoId = current?.videoId
        Task {
            do {
                let cues = try await CaptionLoader.cues(for: track)
                guard selectedCaption == track.languageCode, current?.videoId == videoId else { return }
                captionCues = cues
                if cues.isEmpty { actionMessage = "YouTube returned no captions for this language." }
            } catch {
                actionMessage = error.localizedDescription
            }
        }
    }

    func selectAudioTrack(_ track: AudioTrack) {
        guard let videoURL = currentStream?.videoURL else { return }
        selectedAudioTrack = track.id
        let url = StreamFallback.combineVideoAndAudio(videoURL: videoURL, audioURL: track.url, duration: currentStream?.duration)
        player.load(url: url, start: player.time)
    }

    func setDetails(_ update: (inout WatchDetails) -> Void) {
        guard var value = details else { return }
        update(&value)
        details = value
    }

    /// The queue goes first, then autoplay takes the first related video.
    private func playNextAfterEnd() {
        if sleepTimer.stopsAtVideoEnd {
            sleepTimer.cancel()
            return
        }
        if !queue.isEmpty {
            play(queue.removeFirst(), expand: false)
            refillQueue()
        } else if autoplay, let next = details?.related.first(where: { !$0.isShort }) {
            play(next, expand: false)
        }
    }

    /// Saves the position and handles SponsorBlock's segments as playback advances.
    private func playbackTick(_ time: Double) {
        if let current {
            watchTimer?.tick(
                time, video: current, details: details, kind: isLive ? .live : .video,
                duration: player.duration, speed: player.speed
            )
        }
        guard let current, current.twitchLogin == nil, player.duration > 0 else { return }
        WatchPositions.save(videoId: current.videoId, time: time, duration: player.duration)
        watchReporter?.tick(time)
        handleSponsorSegments(at: time)
    }

    private func handleSponsorSegments(at time: Double) {
        // A Watch Together guest follows the host, whose skips arrive as seeks.
        let active = usesSponsorBlock && !WatchTogether.shared.isGuest ? sponsorSegments.filter { $0.range.contains(time) && !skippedSegments.contains($0.id) } : []
        if let segment = active.first(where: { $0.category.action == .skip }) {
            skip(segment)
        } else {
            let offer = active.first { $0.category.action == .ask }
            if offeredSegment != offer { offeredSegment = offer }
        }
    }

    /// Each segment is skipped once, so scrubbing back into it plays it.
    func skip(_ segment: SponsorSegment) {
        skippedSegments.insert(segment.id)
        offeredSegment = nil
        player.seek(to: segment.range.upperBound)
    }

    private func loadMissingCaptions(videoId: String) async {
        guard captions.isEmpty else { return }
        let found = await StreamLoader.captions(videoId: videoId)
        guard !Task.isCancelled else { return }
        captions = found
        restoreCaption()
    }

    /// The video waits a moment for the account, so it usually starts in the right place.
    private func handoffStart(from start: Double, isNewPlayback: Bool, duration: Int?) async -> Double {
        guard isNewPlayback, let watchReporter else { return start }
        await watchReporter.waitForAccount(steps: Self.handoffWaitSteps)
        return watchReporter.position(local: start, duration: (duration ?? current?.durationSeconds).map(Double.init))
    }

    /// A slower answer still counts: the video moves there, unless you've already moved it yourself.
    private func finishHandoff(videoId: String, local: Double, startedAt: Double, duration: Int?) {
        guard let watchReporter else { return }
        let seconds = (duration ?? current?.durationSeconds).map(Double.init)
        Task {
            await watchReporter.waitForAccount(steps: Self.handoffLateSteps)
            player.note(watchReporter.summary(local: local, duration: seconds))
            let target = watchReporter.position(local: local, duration: seconds)
            guard abs(target - startedAt) > 1 else { return }
            for _ in 0..<Self.handoffLateSteps where !player.isVideoReady {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard current?.videoId == videoId, player.isVideoReady,
                  abs(player.time - startedAt) < Self.handoffUntouched else { return }
            player.seek(to: target)
        }
    }

    private func startStream(videoId: String, start: Double, isNewPlayback: Bool) {
        clearStreamState()
        if isNewPlayback {
            watchTimer?.save()
            watchTimer = WatchTimer()
        }
        guard !startedTwitch(videoId: videoId, start: start) else { return }
        if isNewPlayback {
            watchReporter?.finish()
            watchReporter = WatchReporter(videoId: videoId)
        }
        loadTask = Task { await loadStream(videoId: videoId, start: start, isNewPlayback: isNewPlayback) }
    }

    /// Plays a Twitch channel or past broadcast, which YouTube's watch report doesn't cover. False for anything else.
    private func startedTwitch(videoId: String, start: Double) -> Bool {
        if let login = Twitch.login(inVideoId: videoId) {
            watchReporter?.finish()
            watchReporter = nil
            startTwitch(login)
            return true
        }
        if Twitch.isTwitch(videoId) {
            watchReporter?.finish()
            watchReporter = nil
            startTwitchMedia(videoId: videoId, start: start)
            return true
        }
        return false
    }

    /// A download plays from the phone. Anything else is looked up first.
    private func loadStream(videoId: String, start: Double, isNewPlayback: Bool) async {
        if let local = DownloadStore.shared.stream(videoId: videoId) {
            await playDownloaded(local, videoId: videoId, start: start, isNewPlayback: isNewPlayback)
            return
        }
        do {
            let started = Date()
            let stream = try await StreamLoader.load(videoId: videoId, maxHeight: maxHeight)
            player.note("Stream found in \(Date().timeIntervalSince(started).formatted(.number.precision(.fractionLength(1)))) s: \(stream.origin)")
            guard !Task.isCancelled else { return }
            upcomingStart = nil
            await playStream(stream, videoId: videoId, start: start, isNewPlayback: isNewPlayback)
        } catch let upcoming as UpcomingStream {
            await retry(when: upcoming.start, videoId: videoId, start: start, isNewPlayback: isNewPlayback)
        } catch {
            await showLoadError(error, videoId: videoId)
        }
    }

    /// Counts down to `when`, then loads again: at the start time, and every `upcomingRetry` after it.
    /// Opening another video cancels the wait.
    private func retry(when: Date, videoId: String, start: Double, isNewPlayback: Bool) async {
        guard !Task.isCancelled else { return }
        upcomingStart = when
        let left = when.timeIntervalSinceNow
        try? await Task.sleep(for: left > 0 ? .seconds(left) : Self.upcomingRetry)
        guard !Task.isCancelled else { return }
        await loadStream(videoId: videoId, start: start, isNewPlayback: isNewPlayback)
    }

    private func showLoadError(_ error: Error, videoId: String) async {
        guard !Task.isCancelled else { return }
        let membersOnly = await YouTubeAPI.isMembersOnly(videoId: videoId)
        guard !Task.isCancelled else { return }
        isMembersOnly = membersOnly
        loadError = error.localizedDescription
    }

    private func clearStreamState() {
        loadTask?.cancel()
        streamSummary = nil
        loadError = nil
        upcomingStart = nil
        isMembersOnly = false
        captions = []
        isLive = false
        twitchStream?.stop()
        twitchStream = nil
    }

    private func playDownloaded(_ local: String, videoId: String, start: Double, isNewPlayback: Bool) async {
        streamSummary = "Downloaded"
        let from = await handoffStart(from: start, isNewPlayback: isNewPlayback, duration: nil)
        guard !Task.isCancelled else { return }
        player.load(url: local, start: from)
        if isNewPlayback { finishHandoff(videoId: videoId, local: start, startedAt: from, duration: nil) }
        updateNowPlaying()
        await loadMissingCaptions(videoId: videoId)
    }

    private func playStream(_ stream: LoadedStream, videoId: String, start: Double, isNewPlayback: Bool) async {
        currentStream = stream
        streamSummary = stream.summary
        isLive = stream.isLive
        captions = stream.captions
        restoreCaption()
        let from = stream.isLive ? start : await handoffStart(from: start, isNewPlayback: isNewPlayback, duration: stream.duration)
        guard !Task.isCancelled else { return }
        player.load(url: playbackURL(of: stream), start: from)
        if isNewPlayback, !stream.isLive { finishHandoff(videoId: videoId, local: start, startedAt: from, duration: stream.duration) }
        updateNowPlaying()
        await loadMissingCaptions(videoId: videoId)
        guard !Task.isCancelled else { return }
        await loadStreamExtras(stream, videoId: videoId, isNewPlayback: isNewPlayback)
    }

    /// The end screen cards, audio tracks and preview sheets, after the video has started.
    private func loadStreamExtras(_ stream: LoadedStream, videoId: String, isNewPlayback: Bool) async {
        if isNewPlayback, !stream.isLive {
            let cards = await EndScreenElement.load(videoId: videoId)
            guard !Task.isCancelled else { return }
            endScreen = cards
        }
        if let client = stream.client {
            await loadAudioTracks(videoId: videoId, client: client)
            guard !Task.isCancelled else { return }
        }
        await loadStoryboard(stream, videoId: videoId)
    }

    /// The audio tracks and preview sheets the stream's client reports.
    private func loadAudioTracks(videoId: String, client: YouTubeClient) async {
        let extras = await StreamLoader.extras(videoId: videoId, client: client)
        guard !Task.isCancelled else { return }
        audioTracks = extras.tracks
        if selectedAudioTrack == nil { selectedAudioTrack = extras.tracks.first(where: \.isOriginal)?.id }
        storyboard = extras.storyboard
    }

    /// Preview sheets from the stream, or looked up on their own when it had none.
    private func loadStoryboard(_ stream: LoadedStream, videoId: String) async {
        if storyboard == nil { storyboard = stream.storyboard }
        guard storyboard == nil, !stream.isLive else { return }
        let found = await StreamLoader.storyboard(videoId: videoId)
        guard !Task.isCancelled else { return }
        storyboard = found
    }

    /// A Twitch past broadcast or clip: played straight from Twitch, and sought like a video.
    private func startTwitchMedia(videoId: String, start: Double) {
        isLive = false
        streamSummary = "Twitch"
        loadTask = Task {
            do {
                let found = try await Twitch.mediaURL(videoId: videoId, maxHeight: maxHeight)
                guard !Task.isCancelled else { return }
                guard let url = found else {
                    loadError = "Twitch has no video at this link."
                    return
                }
                player.load(url: url.absoluteString, start: start)
                updateNowPlaying()
            } catch {
                guard !Task.isCancelled else { return }
                loadError = error.localizedDescription
            }
        }
    }

    /// Twitch's playlist goes through a local server that takes the ads out and plays a second copy of the stream meanwhile.
    private func startTwitch(_ login: String) {
        isLive = true
        streamSummary = "Twitch · ads removed"
        loadTask = Task {
            do {
                let url = try await Twitch.playlistURL(channel: login, maxHeight: maxHeight)
                guard !Task.isCancelled else { return }
                let stream = try TwitchStream(channel: login, maxHeight: maxHeight, upstream: url)
                twitchStream = stream
                let address = try await stream.start()
                guard !Task.isCancelled else { return }
                player.load(url: address)
                updateNowPlaying()
            } catch {
                guard !Task.isCancelled else { return }
                loadError = error.localizedDescription
            }
        }
    }

    /// Keeps a dub picked by hand when the stream reloads, such as after a quality change.
    private func playbackURL(of stream: LoadedStream) -> String {
        guard let track = audioTracks.first(where: { $0.id == selectedAudioTrack }), !track.isOriginal,
              let videoURL = stream.videoURL else { return stream.url }
        return StreamFallback.combineVideoAndAudio(videoURL: videoURL, audioURL: track.url, duration: stream.duration)
    }

    /// Captions stay on for the next video, in the language last picked.
    private func restoreCaption() {
        guard selectedCaption == nil,
              let language = UserDefaults.standard.string(forKey: Self.captionLanguageKey),
              let track = captions.first(where: { $0.languageCode == language }) else { return }
        selectCaption(track)
    }

    private func loadDetails(videoId: String) async {
        // A file from the phone has no YouTube page: the watch page shows just its title.
        if videoId.hasPrefix(DownloadStore.localPrefix) { detailsUnavailable = true; return }
        guard let json = await detailsJSON(videoId: videoId) else {
            if current?.videoId == videoId { detailsUnavailable = true }
            return
        }
        guard current?.videoId == videoId else { return }
        let (loaded, chatToken) = await offMain {
            (WatchDetails(json: json, videoId: videoId), JSON.string("continuation", in: JSON.first("liveChatRenderer", in: json)))
        }
        guard current?.videoId == videoId else { return }
        details = loaded
        WatchedChannels.mark(loaded.channelId)
        // A video opened from a link starts with only its id.
        if current?.title.isEmpty == true, let title = JSON.text(JSON.first("title", in: JSON.first("videoPrimaryInfoRenderer", in: json))) {
            current = YouTubeVideo(videoId: videoId, title: title)
            updateNowPlaying()
        }
        liveChatToken = chatToken
        await loadDetailExtras(loaded, videoId: videoId)
    }

    /// YouTube's watch page, or the copy a download saved for when there's no connection.
    private func detailsJSON(videoId: String) async -> [String: Any]? {
        if let fetched = try? await InnerTubeClient.woofplay.next(videoId: videoId) {
            await DownloadStore.shared.keepDetails(fetched, of: videoId)
            return fetched
        }
        return await DownloadStore.shared.savedDetails(of: videoId)
    }

    /// The dislike count, the top comment and whether the video is in Watch Later.
    private func loadDetailExtras(_ loaded: WatchDetails, videoId: String) async {
        async let dislikes = DislikeCounts.fetch(videoId: videoId)
        async let comment = CommentsPage.topComment(token: loaded.commentsToken)
        async let options = PlaylistActions.options(for: [videoId])
        let (dislikeCount, firstComment, playlists) = await (dislikes, comment, options)
        guard current?.videoId == videoId else { return }
        setDetails {
            $0.dislikeCount = dislikeCount
            $0.topComment = firstComment
            $0.isInWatchLater = playlists.contains { $0.id == YouTubeFeeds.watchLaterPlaylistId && $0.containsVideo }
        }
    }

    private var activePlayer: MpvPlayer { shortsModel?.player ?? player }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            self?.activePlayer.setPaused(false)
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.activePlayer.setPaused(true)
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.activePlayer.togglePause()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            activePlayer.seek(to: event.positionTime)
            return .success
        }
        nowPlayingSubscriptions = [
            // These fire just before the value changes, so the update waits for the next turn.
            player.$duration.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateNowPlaying() },
            player.$isPaused.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateNowPlaying() },
            player.$isBuffering.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateNowPlaying() },
            // A stream that won't play shouldn't come back from the cache when the video is opened again.
            player.$errorText.compactMap { $0 }.sink { [weak self] _ in
                guard let videoId = self?.current?.videoId else { return }
                Task { await StreamLoader.forget(videoId: videoId) }
            },
            player.clock.$time.sink { [weak self] time in self?.playbackTick(time) }
        ]
    }

    /// What's playing: the Short while Shorts are open, otherwise the video.
    private var nowPlaying: (video: YouTubeVideo, player: MpvPlayer)? {
        if let model = shortsModel { return model.currentVideo.map { ($0, model.player) } }
        return current.map { ($0, player) }
    }

    private func updateNowPlaying() {
        guard let playing = nowPlaying else { return }
        let video = playing.video, player = playing.player
        let isStream = video.isLive || (shortsModel == nil && isLive)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelTitle ?? "",
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.time,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPaused ? 0.0 : player.speed,
            MPNowPlayingInfoPropertyIsLiveStream: isStream,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        // A video opened from a link has no avatar until its page loads.
        let avatar = shortsModel == nil ? details?.channelAvatar : nil
        let address = NowPlayingArt.address(for: video, isLive: isStream, channelAvatar: avatar)
        if let artwork = nowPlayingArtwork, artwork.address == address {
            info[MPMediaItemPropertyArtwork] = artwork.art
        } else {
            loadArtwork(address, fallback: video.cover, isShort: video.isShort)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Loads once per picture, then updates the Lock Screen again with it.
    /// Not every Short has an upright cover, so a missing one falls back to the usual thumbnail.
    private func loadArtwork(_ address: String, fallback: String, isShort: Bool) {
        guard artworkLoading != address else { return }
        artworkLoading = address
        artworkTask?.cancel()
        artworkTask = Task {
            var image = try? await ImageStore.load(address, maxPixels: Self.artworkPixels)
            if image == nil, fallback != address {
                image = try? await ImageStore.load(fallback, maxPixels: Self.artworkPixels)
            }
            guard !Task.isCancelled, let image else { return }
            let shown = isShort ? NowPlayingArt.squared(image) : image
            nowPlayingArtwork = (address, NowPlayingArt.artwork(shown))
            updateNowPlaying()
        }
    }
}

extension CommentsPage {
    /// YouTube sorts comments by relevance first, so this is the one it would show.
    static func topComment(token: String?) async -> Comment? {
        guard let token, let json = try? await InnerTubeClient.woofplay.next(continuation: token) else { return nil }
        guard let item = CommentsParser.parseCommentsPage(json).items.first else { return nil }
        return Comment(item, extras: CommentExtras.all(in: json)[item.id])
    }
}
