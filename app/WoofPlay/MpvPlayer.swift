import AVFoundation
import CoreImage
import MPVKit
import Network
import SwiftUI

/// mpv's option order comes from Woof Music's PlayerController.
/// mpv calls can block for seconds while a stream opens, so they all run on `queue`.
/// The UI only ever touches the published values, which change on the main thread.
final class MpvPlayer: ObservableObject {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// The playback position, apart from the player: only the views that show it redraw as it ticks.
    let clock = PlayerClock()
    var time: Double { clock.time }
    @Published private(set) var speed = 1.0
    /// False until the new video can play, even with nothing showing it.
    @Published private(set) var isVideoReady = false
    /// False until the new video has been on screen. From then on, its last frame stays in `stillLayer`.
    @Published private(set) var hasPicture = false
    @Published private(set) var duration: Double = 0
    /// The picture's width over its height, so overlays can sit on the picture itself.
    @Published private(set) var videoAspect = Double(Layout.videoAspect)
    @Published private(set) var isPaused = false
    @Published private(set) var isBuffering = false
    @Published private(set) var errorText: String?
    /// A live stream can't be sought: mpv never reports that such a seek finished.
    @Published var isLiveStream = false
    /// How far a live stream has fallen behind since it started: the wall-clock time gone by
    /// minus the stream time played. Pauses and stalls add to it; Go Live sets it back to 0.
    @Published private(set) var liveDelay: Double = 0
    private var liveStart: (wall: Date, position: Double)?
    /// The length the feed gave, for the floating window until mpv knows it.
    var expectedDuration = 0.0
    private(set) var recentLog: [String] = []
    private var loadStarted: Date?

    /// mpv puts its frames here. It's the kind of layer Apple's Picture in Picture window can show.
    let videoLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        // Clear, so `stillLayer` shows through.
        layer.backgroundColor = UIColor.clear.cgColor
        return layer
    }()
    /// The video's last frame, right under `videoLayer`. mpv erases the picture when its output opens or closes:
    /// in the background, when a stream loads again, after an error and at the end. This then shows instead of black.
    let stillLayer: CALayer = {
        let layer = CALayer()
        // These change at once, instead of fading.
        layer.actions = ["contents": NSNull(), "hidden": NSNull()]
        return layer
    }()
    /// Called on the main thread when a video plays to its end.
    var onEnded: (() -> Void)?
    private var loadedURL: String?
    private(set) var hasEnded = false

    private let queue = DispatchQueue(label: "com.laskywolf.woofplay.mpv")
    private var mpv: OpaquePointer?
    private var videoEnabled = true
    /// Changes only on `queue`.
    private var picture = Picture.shown
    private var readySince = Date.distantPast
    /// Goes up with each new video, so the one before can't leave its still behind.
    private var stillNumber = 0
    private var lastStill = Date.distantPast
    /// iOS may not let the app draw a still unless it's active.
    private var isAppActive = true
    private var decoderResets = 0
    private var resyncs = 0
    private var lastDropCount = 0
    private var wasPlayingBeforeInterruption = false
    private var observers: [Any] = []

    private static let logLimit = 100
    private static let frameContext = CIContext(options: [.cacheIntermediates: false])
    private static let stillQueue = DispatchQueue(label: "com.laskywolf.woofplay.still", qos: .userInitiated)
    /// Sharp enough to fill the screen.
    private static let stillWidth: CGFloat = 1920
    // ponytail: errors and the end give no warning, so their still can be this many seconds old. Save more often if it shows.
    private static let stillInterval: TimeInterval = 1
    private static let output = "avfoundation"
    /// While nothing shows the picture, this keeps mpv's clock close to the sound. Key frames alone can be 5 seconds apart.
    private static let readyFilter = "fps=\(Int(ticksPerSecond))"
    /// mpv can decode only the key frames of these. VP9 would decode every frame, which is too much work in the background.
    private static let readyFormats: Set<String> = ["h264", "hevc", "av1"]
    /// How long the picture's data keeps coming on cellular or a hotspot while nothing shows it.
    private static let meteredReadyTime: TimeInterval = 60
    private static let ticksPerSecond = 4.0
    /// Tries per video before leaving a failed picture alone, so it can't loop forever.
    private static let maxDecoderResets = 3
    private static let smoothnessCheck: DispatchTimeInterval = .seconds(3)
    /// Seconds the picture may trail the sound before it's put back in step.
    private static let maxDrift = 0.5
    private static let maxDropsPerCheck = 20
    private static let maxResyncs = 3
    private var smoothnessTimer: DispatchSourceTimer?

    /// How far ahead mpv downloads. On cellular or a hotspot it stops sooner,
    /// so a video skipped after a few seconds hasn't cost two minutes of data.
    private static let buffer = (seconds: "120", bytes: "200M")
    private static let meteredBuffer = (seconds: "30", bytes: "50M")
    private static let network: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "player.network"))
        return monitor
    }()

    init() {
        _ = Self.network
        observeAudioSession()
        queue.async { [weak self] in self?.startMpv() }
    }

    func load(url: String, start: Double = 0) {
        keepStill()
        loadedURL = url
        liveStart = nil
        liveDelay = 0
        hasEnded = false
        loadStarted = Date()
        errorText = nil
        isBuffering = true
        isPaused = false
        queue.async { [self] in
            decoderResets = 0
            resyncs = 0
            lastDropCount = 0
            activateAudioSession()
            guard let mpv else { return }
            mpv_set_property_string(mpv, "pause", "no")
            // Read per video: a change of network mid-video applies from the next one.
            let buffer = Self.network.currentPath.isExpensive ? Self.meteredBuffer : Self.buffer
            mpv_set_property_string(mpv, "cache-secs", buffer.seconds)
            mpv_set_property_string(mpv, "demuxer-max-bytes", buffer.bytes)
            let arguments = start > 0
                ? ["loadfile", url, "replace", "-1", "start=\(start)"]
                : ["loadfile", url, "replace"]
            _ = arguments.withUnsafeCArg { mpv_command(mpv, $0) }
        }
    }

    private enum Picture {
        case shown
        /// Drawn to nothing, but its data keeps coming, so it comes back at once.
        case ready
        /// Not even downloaded. To bring it back, mpv downloads the picture and the sound again.
        case off
    }

    /// Off while nothing shows the video, such as in the background, where iOS takes the decoder and the graphics chip away.
    func setVideoEnabled(_ enabled: Bool) {
        guard enabled != videoEnabled else { return }
        videoEnabled = enabled
        queue.async { [self] in
            guard let mpv else { return }
            if enabled { showPicture(mpv) } else { hidePicture(mpv) }
        }
    }

    /// Runs on `queue`.
    private func hidePicture(_ mpv: OpaquePointer) {
        picture = .ready
        readySince = Date()
        // Changing the output starts a new decoder, which reads the frames to skip. Without
        // a screen to draw to, it isn't the phone's own decoder, and the filter gets plain frames.
        mpv_set_property_string(mpv, "vd-lavc-skipframe", "nonkey")
        mpv_set_property_string(mpv, "vo", "null")
        mpv_set_property_string(mpv, "vf", Self.readyFilter)
        saveWork()
    }

    /// Runs on `queue`.
    private func showPicture(_ mpv: OpaquePointer) {
        let wasOff = picture == .off
        picture = .shown
        decoderResets = 0
        mpv_set_property_string(mpv, "vd-lavc-skipframe", "default")
        mpv_set_property_string(mpv, "vf", "")
        // mpv also seeks to the same spot, which puts the picture in step with the sound.
        mpv_set_property_string(mpv, "vo", Self.output)
        guard wasOff else { return }
        mpv_set_property_string(mpv, "vid", "auto")
        _ = ["seek", "0", "relative+exact"].withUnsafeCArg { mpv_command(mpv, $0) }
    }

    /// Runs on `queue`. Turns a hidden picture off when keeping it ready takes too much work or mobile data.
    /// Paused, it takes neither. The next video may be in another format, so this is checked again as it plays.
    private func saveWork() {
        guard let mpv, picture == .ready, value("pause", mpv) == "no", let format = value("video-format", mpv) else { return }
        let hasWaited = Date().timeIntervalSince(readySince) > Self.meteredReadyTime
        guard !Self.readyFormats.contains(format) || (hasWaited && Self.network.currentPath.isExpensive) else { return }
        picture = .off
        mpv_set_property_string(mpv, "vid", "no")
    }

    /// Runs on `queue`. A picture that falls behind or drops many frames is put back in step.
    // ponytail: the thresholds are guesses; tune them from the log if a resync shows up when nothing lagged.
    private func checkSmoothness() {
        guard let mpv, picture == .shown, resyncs < Self.maxResyncs,
              value("pause", mpv) == "no", value("paused-for-cache", mpv) == "no" else { return }
        let drops = Int(value("frame-drop-count", mpv) ?? "") ?? 0
        let drift = abs(Double(value("avsync", mpv) ?? "") ?? 0)
        defer { lastDropCount = drops }
        guard drift > Self.maxDrift || drops - lastDropCount >= Self.maxDropsPerCheck else { return }
        resyncs += 1
        publish { $0.addLog("[player] put the picture back in step at \($0.time.clockText)") }
        _ = ["seek", "0", "relative+exact"].withUnsafeCArg { mpv_command(mpv, $0) }
    }

    private func value(_ name: String, _ mpv: OpaquePointer) -> String? {
        guard let text = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(text) }
        return String(cString: text)
    }

    func togglePause() {
        setPaused(!isPaused)
    }

    func setPaused(_ paused: Bool) {
        if !paused, hasEnded, let loadedURL {
            load(url: loadedURL)
            return
        }
        isPaused = paused
        setProperty("pause", paused ? "yes" : "no")
    }

    func seek(to seconds: Double) {
        // An invalid time would crash whatever draws it.
        guard seconds.isFinite, !isLiveStream else { return }
        if hasEnded, let loadedURL {
            load(url: loadedURL, start: seconds)
            return
        }
        clock.time = seconds
        isBuffering = true
        command(["seek", String(seconds), "absolute"])
    }

    func skip(by seconds: Double) {
        let target = max(time + seconds, 0)
        seek(to: duration > 0 ? min(target, duration) : target)
    }

    /// Opens the stream again, which starts at its newest moment.
    func goLive() {
        guard isLiveStream, let loadedURL else { return }
        load(url: loadedURL)
    }

    /// Runs on the main thread with each new position.
    fileprivate func measureLiveDelay(at position: Double) {
        guard isLiveStream else { return }
        let raw = liveStart.map { Date().timeIntervalSince($0.wall) - (position - $0.position) }
        // No start yet, or the position jumped ahead of the clock as a new stream began: measure from here.
        // A second of slack, since positions arrive in quarter-second steps.
        guard let raw, raw > -1 else {
            liveStart = (Date(), position)
            liveDelay = 0
            return
        }
        let delay = max(raw, 0)
        // Whole seconds, so the views showing it redraw once a second at most.
        if delay.rounded() != liveDelay.rounded() { liveDelay = delay }
    }

    func stop() {
        loadedURL = nil
        hasEnded = false
        clock.time = 0
        duration = 0
        isBuffering = false
        hasPicture = false
        stillNumber += 1
        stillLayer.contents = nil
        command(["stop"])
    }

    /// Silences the old video as soon as the next one is picked.
    func prepareForNewVideo() {
        stop()
        isVideoReady = false
        isBuffering = true
    }

    func setSpeed(_ speed: Double) {
        self.speed = speed
        setProperty("speed", String(speed))
    }

    /// The picture showing right now, shrunk to this width. Nil until the video has a frame.
    func currentFrame(width: CGFloat) -> UIImage? {
        displayedImage().flatMap { Self.draw($0, width: width) }.map { UIImage(cgImage: $0) }
    }

    private func displayedImage() -> CIImage? {
        guard isVideoReady, let buffer = videoLayer.sampleBufferRenderer.displayedPixelBuffer() else { return nil }
        return CIImage(cvPixelBuffer: buffer)
    }

    private static func draw(_ image: CIImage, width: CGFloat) -> CGImage? {
        let scale = width / max(image.extent.width, 1)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return frameContext.createCGImage(small, from: small.extent)
    }

    /// Runs on the main thread. It takes the frame at once, before mpv can erase it, and draws it
    /// off the main thread. With no frame to take, the last still stays.
    private func keepStill() {
        guard isAppActive, videoEnabled, hasPicture, let image = displayedImage() else { return }
        lastStill = Date()
        let number = stillNumber
        Self.stillQueue.async { [weak self] in
            guard let still = Self.draw(image, width: min(Self.stillWidth, image.extent.width)) else { return }
            self?.publish {
                if $0.stillNumber == number { $0.stillLayer.contents = still }
            }
        }
    }

    /// What mpv is doing right now, for the Diagnostics page.
    func diagnostics() async -> String {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let lines = ["aid", "ao", "audio-codec-name", "audio-params/format", "mute", "volume", "hwdec-current", "video-params/h", "demuxer-cache-duration", "paused-for-cache"].map { name -> String in
                    guard let mpv, let value = mpv_get_property_string(mpv, name) else { return "\(name): none" }
                    defer { mpv_free(value) }
                    return "\(name): \(String(cString: value))"
                }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    private func startMpv() {
        guard let mpv = mpv_create() else {
            publish { $0.errorText = "mpv could not start" }
            return
        }
        mpv_request_log_messages(mpv, "warn")
        var layerAddress = Int64(Int(bitPattern: Unmanaged.passUnretained(videoLayer).toOpaque()))
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &layerAddress)
        mpv_set_option_string(mpv, "vo", Self.output)
        mpv_set_option_string(mpv, "avfoundation-composite-osd", "yes")
        mpv_set_option_string(mpv, "hwdec", "videotoolbox")
        mpv_set_option_string(mpv, "hwdec-codecs", "all")
        mpv_set_option_string(mpv, "hwdec-software-fallback", "yes")
        mpv_set_option_string(mpv, "audio-exclusive", "yes")
        mpv_set_option_string(mpv, "cache", "yes")
        mpv_set_option_string(mpv, "cache-secs", Self.buffer.seconds)
        mpv_set_option_string(mpv, "demuxer-max-bytes", Self.buffer.bytes)

        let status = mpv_initialize(mpv)
        guard status >= 0 else {
            let message = String(cString: mpv_error_string(status))
            publish { $0.errorText = "mpv could not start: \(message)" }
            mpv_destroy(mpv)
            return
        }

        if let certificates = Bundle.main.path(forResource: "cacert", ofType: "pem") {
            mpv_set_property_string(mpv, "tls-ca-file", certificates)
            mpv_set_property_string(mpv, "tls-verify", "yes")
        }
        mpv_set_property_string(mpv, "user-agent", Self.userAgent)
        mpv_observe_property(mpv, 0, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 1, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(mpv, 2, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 3, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(mpv, 4, "video-params/aspect", MPV_FORMAT_DOUBLE)
        self.mpv = mpv

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.smoothnessCheck, repeating: Self.smoothnessCheck)
        timer.setEventHandler { [weak self] in
            self?.checkSmoothness()
            self?.saveWork()
        }
        timer.resume()
        smoothnessTimer = timer

        Thread { [weak self] in
            Self.runEvents(mpv, player: self)
        }.start()
    }

    func setProperty(_ name: String, _ value: String) {
        queue.async { [self] in
            guard let mpv else { return }
            mpv_set_property_string(mpv, name, value)
        }
    }

    private func command(_ arguments: [String]) {
        queue.async { [self] in
            guard let mpv else { return }
            _ = arguments.withUnsafeCArg { mpv_command(mpv, $0) }
        }
    }

    /// A line in Diagnostics, for measuring what can only be measured on the phone.
    func note(_ line: String) {
        addLog(line, level: "NOTICE")
    }

    private func addLog(_ line: String, level: String = "WARNING") {
        FileLog.shared.append("player", level, line)
        recentLog = Array((recentLog + [FileLog.safe(line)]).suffix(Self.logLimit))
    }

    private func publish(_ change: @escaping (MpvPlayer) -> Void) {
        DispatchQueue.main.async { [weak self] in
            if let self { change(self) }
        }
    }

    // MARK: - Audio session

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormAudio)
        try? session.setActive(true)
    }

    /// A call, Siri or another app takes the audio away. Without this, mpv keeps
    /// playing into a dead audio output and the video runs on in silence.
    private func observeAudioSession() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                self?.handleInterruption(note)
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                self?.restoreAudio()
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                self?.handleRouteChange(note)
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard self?.isVideoReady == true else { return }
                self?.queue.async { self?.activateAudioSession() }
                self?.retryFailedPicture()
            },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.keepStill()
                self?.isAppActive = false
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.isAppActive = true
            },
            // iOS can take the video decoder away in the background, which leaves the picture black.
            videoLayer.observe(\.status, options: [.new]) { [weak self] layer, _ in
                if layer.status == .failed { self?.resetDecoder() }
            }
        ]
    }

    /// The picture can fail in the background, such as in a locked phone's floating window. The decoder
    /// can't restart there, so the tries made in the background don't count.
    private func retryFailedPicture() {
        guard videoEnabled, videoLayer.status == .failed else { return }
        queue.async { [self] in decoderResets = 0 }
        resetDecoder()
    }

    private func resetDecoder() {
        queue.async { [self] in
            guard let mpv, picture == .shown, decoderResets < Self.maxDecoderResets else { return }
            decoderResets += 1
            publish { $0.addLog("[player] restarted the decoder at \($0.time.clockText)") }
            mpv_set_property_string(mpv, "hwdec", "no")
            mpv_set_property_string(mpv, "hwdec", "videotoolbox")
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = !isPaused && isVideoReady
            if wasPlayingBeforeInterruption { setPaused(true) }
        case .ended:
            restoreAudio()
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            if wasPlayingBeforeInterruption, options?.contains(.shouldResume) == true { setPaused(false) }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    /// Unplugging headphones pauses, like every Apple player. Other route changes rebuild the output.
    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              isVideoReady else { return }
        switch reason {
        case .oldDeviceUnavailable:
            setPaused(true)
            restoreAudio()
        case .newDeviceAvailable:
            restoreAudio()
        default:
            break
        }
    }

    private func restoreAudio() {
        queue.async { [self] in activateAudioSession() }
        command(["ao-reload"])
    }

    // MARK: - Events

    private static func runEvents(_ mpv: OpaquePointer, player: MpvPlayer?) {
        weak var player = player
        var lastTick = -1
        while true {
            guard let event = mpv_wait_event(mpv, 1) else { continue }
            switch event.pointee.event_id {
            case MPV_EVENT_SHUTDOWN:
                return
            case MPV_EVENT_LOG_MESSAGE:
                guard let message = event.pointee.data?.load(as: mpv_event_log_message.self),
                      let text = message.text, let prefix = message.prefix else { continue }
                let line = "[\(String(cString: prefix))] \(String(cString: text))".trimmingCharacters(in: .whitespacesAndNewlines)
                player?.publish { $0.addLog(line) }
            case MPV_EVENT_PLAYBACK_RESTART:
                player?.publish {
                    if let started = $0.loadStarted {
                        $0.addLog("First frame after \(Date().timeIntervalSince(started).formatted(.number.precision(.fractionLength(1)))) s", level: "NOTICE")
                        $0.loadStarted = nil
                    }
                    $0.isBuffering = false
                    $0.isVideoReady = true
                    if $0.videoEnabled { $0.hasPicture = true }
                }
            case MPV_EVENT_PROPERTY_CHANGE:
                guard let property = event.pointee.data?.load(as: mpv_event_property.self) else { continue }
                handlePropertyChange(property, player: player, lastTick: &lastTick)
            case MPV_EVENT_END_FILE:
                guard let end = event.pointee.data?.load(as: mpv_event_end_file.self) else { continue }
                handleEndFile(end, player: player)
            default:
                break
            }
        }
    }

    private static func handlePropertyChange(_ property: mpv_event_property, player: MpvPlayer?, lastTick: inout Int) {
        guard let namePointer = property.name else { return }
        let name = String(cString: namePointer)
        if property.format == MPV_FORMAT_FLAG {
            handleFlag(name, isOn: property.data?.load(as: Int32.self) != 0, player: player)
        } else if property.format == MPV_FORMAT_DOUBLE, let value = property.data?.load(as: Double.self), value.isFinite {
            handleNumber(name, value: value, player: player, lastTick: &lastTick)
        }
    }

    /// `pause` or `paused-for-cache`.
    private static func handleFlag(_ name: String, isOn: Bool, player: MpvPlayer?) {
        if name == "pause" {
            player?.publish { $0.isPaused = isOn }
        } else {
            player?.publish {
                $0.isBuffering = isOn
                if isOn {
                    $0.keepStill()
                    $0.addLog("[player] ran out of video at \($0.time.clockText)")
                }
            }
        }
    }

    /// `duration`, `video-params/aspect` or the play position.
    private static func handleNumber(_ name: String, value: Double, player: MpvPlayer?, lastTick: inout Int) {
        if name == "duration" {
            player?.publish { $0.duration = value }
        } else if name == "video-params/aspect" {
            if value > 0 { player?.publish { $0.videoAspect = value } }
        } else if Int(value * ticksPerSecond) != lastTick {
            lastTick = Int(value * ticksPerSecond)
            player?.publish {
                $0.clock.time = value
                $0.measureLiveDelay(at: value)
                if Date().timeIntervalSince($0.lastStill) >= Self.stillInterval { $0.keepStill() }
            }
        }
    }

    private static func handleEndFile(_ end: mpv_event_end_file, player: MpvPlayer?) {
        if end.reason == MPV_END_FILE_REASON_EOF {
            player?.publish {
                $0.hasEnded = true
                $0.isPaused = true
                $0.isBuffering = false
                $0.onEnded?()
            }
        }
        guard end.reason == MPV_END_FILE_REASON_ERROR else { return }
        let message = String(cString: mpv_error_string(end.error))
        player?.publish {
            $0.errorText = "Playback failed: \(message)"
            $0.isBuffering = false
        }
    }
}

extension Array where Element == String {
    func withUnsafeCArg<T>(_ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> T) -> T {
        let cstrings = map { strdup($0) }
        defer { cstrings.forEach { free($0) } }
        var pointers = cstrings.map { UnsafePointer($0) } + [nil]
        return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress) }
    }
}

final class PlayerClock: ObservableObject {
    @Published fileprivate(set) var time: Double = 0
}

struct MpvVideoView: UIViewRepresentable {
    let player: MpvPlayer
    /// Only one view can hold the video layer. This one takes it when this turns true.
    var isActive = true
    /// Fills the view and crops what's outside, instead of leaving black bars.
    var fills = false

    func makeUIView(context: Context) -> MpvVideoUIView {
        MpvVideoUIView(player: player)
    }

    func updateUIView(_ view: MpvVideoUIView, context: Context) {
        view.fills = fills
        view.isActive = isActive
    }
}

final class MpvVideoUIView: UIView {
    private let player: MpvPlayer
    var fills = false {
        didSet {
            guard fills != oldValue else { return }
            if isActive {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.25)
                // It would already be at its new size, and show around the video as that changes size.
                player.stillLayer.isHidden = true
                CATransaction.setCompletionBlock { [player] in player.stillLayer.isHidden = false }
                player.videoLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
                CATransaction.commit()
            }
            setNeedsLayout()
        }
    }
    var isActive = true {
        didSet {
            if isActive != oldValue { setNeedsLayout() }
        }
    }

    init(player: MpvPlayer) {
        self.player = player
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard isActive, bounds.width > 0, bounds.height > 0 else { return }
        let videoLayer = player.videoLayer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if videoLayer.superlayer !== layer {
            layer.addSublayer(player.stillLayer)
            layer.addSublayer(videoLayer)
        }
        videoLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        videoLayer.frame = bounds
        player.stillLayer.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        player.stillLayer.frame = bounds
        CATransaction.commit()
    }
}
