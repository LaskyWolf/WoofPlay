import AVKit
import SwiftUI
import SwiftyTube

/// The controls on the floating card: the video shows above, then its title, pause and close.
struct MiniControls: View {
    @ObservedObject var player: MpvPlayer
    let title: String?
    let videoAreaHeight: CGFloat
    let onExpand: () -> Void
    let onClose: () -> Void
    let onDragChanged: (DragGesture.Value) -> Void
    let onDragEnded: (DragGesture.Value) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: videoAreaHeight)
            HStack(spacing: 0) {
                Text(title ?? "")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.leading, Layout.rowSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    player.togglePause()
                } label: {
                    Label {
                        Text(player.isPaused ? "Play" : "Pause")
                    } icon: {
                        PlayPauseGlyph(isPaused: player.isPaused, size: 17)
                            .foregroundStyle(.tint)
                    }
                }
                .sensoryFeedback(.impact(weight: .medium), trigger: player.isPaused)
                .padding(.trailing, Layout.rowPadding)
            }
            .labelStyle(MiniGlyphLabelStyle())
            .buttonStyle(ZoomPressStyle())
            .frame(maxHeight: .infinity)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onExpand)
        // Closing is a drag to the bottom edge, so VoiceOver gets it as an action.
        .accessibilityAction(named: "Close", onClose)
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged(onDragChanged)
                .onEnded(onDragEnded)
        )
    }
}

/// An icon with a full size tap target inside the card's strip.
private struct MiniGlyphLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 44, height: 44)
            .contentShape(.rect)
    }
}

/// Playback progress in a straight line across the card's whole bottom, cut by its corners.
/// Its own view, so only the line redraws as the time ticks.
struct CardEdgeProgress: View {
    @ObservedObject var clock: PlayerClock
    @ObservedObject var player: MpvPlayer
    let radius: CGFloat
    /// Woof Music's mini player line: thin, in the accent colour, with no track behind it.
    private static let lineHeight: CGFloat = 2

    private var duration: Double { player.duration }

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(.tint).frame(width: geometry.size.width * min(clock.time / max(duration, 1), 1))
                .frame(height: Self.lineHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .clipShape(.rect(cornerRadius: radius, style: .circular))
        .allowsHitTesting(false)
    }
}

/// Woof Music's ProgressBar: a thin track that thickens while scrubbing.
struct ProgressBar: View {
    @Binding var progress: Double
    /// Where chapters start, from 0 to 1. The bar splits at each one.
    var marks: [Double] = []
    /// Colored parts of the video, drawn over the bar.
    var highlights: [BarHighlight] = []
    /// Shows the bar as thick as while scrubbing, for scrubbing that happens elsewhere.
    var isEmphasized = false
    let onEditingChanged: (Bool) -> Void
    @GestureState private var isScrubbing = false
    @State private var didStartEditing = false
    /// A segment of a few seconds in a long video stays visible.
    private static let minHighlightWidth: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            let isThick = isScrubbing || isEmphasized
            let inset: CGFloat = isThick ? 0 : Layout.chipSpacing
            let trackWidth = max(0, geometry.size.width - inset * 2)
            let height: CGFloat = isThick ? 12 : (marks.isEmpty ? 5 : 7)
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.3)).frame(height: height)
                Rectangle().fill(.tint).frame(width: trackWidth * min(max(progress, 0), 1), height: height)
                ForEach(highlights) { highlight in
                    Rectangle()
                        .fill(highlight.color)
                        .frame(width: max(trackWidth * (highlight.end - highlight.start), Self.minHighlightWidth), height: height)
                        .offset(x: trackWidth * highlight.start)
                }
            }
            .frame(height: height)
            .clipShape(BarSegments(marks: marks, position: progress, otherHeight: isThick ? 6 : 3))
            .padding(.horizontal, inset)
            .animation(.easeInOut(duration: 0.2), value: isThick)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isScrubbing) { _, active, _ in active = true }
                    .onChanged { value in
                        if !didStartEditing {
                            didStartEditing = true
                            onEditingChanged(true)
                        }
                        progress = Double(min(max(value.location.x / max(geometry.size.width, 1), 0), 1))
                    }
                    .onEnded { _ in
                        didStartEditing = false
                        onEditingChanged(false)
                    }
            )
            .onChange(of: isScrubbing) { _, scrubbing in
                // A cancelled drag never calls onEnded, so the edit finishes here.
                if !scrubbing, didStartEditing {
                    didStartEditing = false
                    onEditingChanged(false)
                }
            }
        }
        .frame(height: 24)
    }
}

/// One rounded piece per chapter, with a small gap between them.
/// The chapter at `position` fills the height, and the others are thinner, as on YouTube.
private struct BarSegments: Shape {
    let marks: [Double]
    let position: Double
    var otherHeight: CGFloat
    private static let gap: CGFloat = 2

    var animatableData: CGFloat {
        get { otherHeight }
        set { otherHeight = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let edges = [0] + marks + [1]
        var path = Path()
        for (start, end) in zip(edges, edges.dropFirst()) {
            let isCurrent = start <= position && (position < end || end == 1)
            let height = isCurrent ? rect.height : min(otherHeight, rect.height)
            let x = rect.minX + rect.width * start + (start > 0 ? Self.gap / 2 : 0)
            let width = rect.width * (end - start) - (start > 0 ? Self.gap / 2 : 0) - (end < 1 ? Self.gap / 2 : 0)
            path.addRoundedRect(in: CGRect(x: x, y: rect.midY - height / 2, width: max(width, 1), height: height), cornerSize: CGSize(width: height / 2, height: height / 2))
        }
        return path
    }
}

/// Shows one frame by moving the whole sheet behind a small window.
private struct StoryboardPreview: View {
    let storyboard: Storyboard
    let seconds: Double
    let width: CGFloat

    private static let radius: CGFloat = 10

    var body: some View {
        let frame = storyboard.frame(at: seconds)
        let scale = width / storyboard.frameSize.width
        let height = storyboard.frameSize.height * scale
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        CachedImage(url: frame.url?.absoluteString, maxPixels: nil)
            .frame(width: width * CGFloat(storyboard.columns), height: height * CGFloat(storyboard.rows))
            .offset(x: -width * CGFloat(frame.column), y: -height * CGFloat(frame.row))
            .frame(width: width, height: height, alignment: .topLeading)
            .background(Color.black)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white, lineWidth: 2) }
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
    }
}

/// The progress bar and times, as in Woof Music's player. Only this part redraws as the time ticks.
struct PlayerProgress: View {
    @ObservedObject var clock: PlayerClock
    let player: MpvPlayer
    let duration: Double
    let isFullscreen: Bool
    let storyboard: Storyboard?
    let chapters: [Chapter]
    let segments: [SponsorSegment]
    let onScrubbing: (Bool) -> Void
    private static let timeDrop: CGFloat = 5
    private static let widePreview: CGFloat = 220
    /// Fits the height of the video on the page, with the time under it.
    private static let narrowPreview: CGFloat = 176
    @State private var position = 0.0
    @State private var isEditing = false
    @State private var barWidth: CGFloat = 0

    var body: some View {
        let total = max(duration, 1)
        let shownTime = isEditing ? position * total : clock.time
        let chapter = chapters.last { $0.start <= shownTime }
        let segment = segments.first { $0.range.contains(shownTime) }
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                timeLabels(shownTime: shownTime, chapter: chapter, segment: segment)
                    // The buttons beside it need their 44 pt, so this reaches into the bar's empty space.
                    .offset(y: Self.timeDrop)
                Spacer(minLength: 0)
                RoutePicker().frame(width: 44, height: 44)
                fullscreenButton
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 3)
            .padding(.leading, Layout.chipSpacing)
            .opacity(isEditing ? 0 : 1)
            .animation(.easeOut(duration: 0.15), value: isEditing)
            // In this row's place without taking up room, so the controls don't move while scrubbing.
            .overlay(alignment: .bottom) {
                if isEditing { preview(at: shownTime, chapter: chapter, segment: segment) }
            }

            if !player.isLiveStream {
                progressBar(total: total)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .sensoryFeedback(.selection, trigger: chapter?.start) { _, _ in isEditing }
    }

    /// The time, the chapter and the SponsorBlock segment, over the start of the bar.
    private func timeLabels(shownTime: Double, chapter: Chapter?, segment: SponsorSegment?) -> some View {
        HStack(alignment: .bottom) {
            // A live stream shows its LIVE tag on the video instead, all the time.
            if !player.isLiveStream {
                Text("\(shownTime.clockText) | \(duration.clockText)")
            }
            if let chapter {
                chapterMenu(current: chapter)
            }
            if let segment {
                HStack(spacing: Layout.chipSpacing / 2) {
                    Circle().fill(segment.category.color).frame(width: 8, height: 8)
                    Text(segment.category.title).font(.caption2.weight(.semibold))
                }
                .fixedSize()
            }
        }
    }

    private var fullscreenButton: some View {
        Button {
            Orientation.setFullscreen(!isFullscreen)
        } label: {
            Label {
                Text(isFullscreen ? "Exit Full Screen" : "Full Screen")
            } icon: {
                Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
        }
        .buttonStyle(PlayerPressStyle())
        .labelStyle(PlayerGlyphLabelStyle(size: 15))
    }

    private func progressBar(total: Double) -> some View {
        ProgressBar(
            progress: Binding(get: { isEditing ? position : clock.time / total }, set: { position = $0 }),
            marks: chapters.dropFirst().map { $0.start / total },
            highlights: segments.map { BarHighlight(id: $0.id, start: $0.range.lowerBound / total, end: min($0.range.upperBound / total, 1), color: $0.category.color) },
            onEditingChanged: { editing in
                if editing {
                    position = clock.time / total
                } else {
                    player.seek(to: position * total)
                }
                isEditing = editing
                onScrubbing(editing)
            }
        )
    }

    /// The frame under the finger, and its time on a pill. It follows the finger along the bar and stops at the edges.
    private func preview(at time: Double, chapter: Chapter?, segment: SponsorSegment?) -> some View {
        let width = isFullscreen ? Self.widePreview : Self.narrowPreview
        let half = width / 2
        let x = min(max(position * barWidth, half), max(barWidth - half, half)) - barWidth / 2
        return VStack(spacing: Layout.chipSpacing) {
            if let storyboard {
                StoryboardPreview(storyboard: storyboard, seconds: time, width: width)
            }
            HStack(spacing: Layout.rowPadding) {
                if let segment {
                    Circle().fill(segment.category.color).frame(width: 8, height: 8)
                }
                Text(time.clockText)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .fixedSize()
                if let name = segment?.category.title ?? chapter?.title {
                    Text(name).lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(.black.opacity(0.6), in: .capsule)
            .frame(maxWidth: width)
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .offset(x: x)
        .allowsHitTesting(false)
    }

    /// The name of the current chapter. It lists all of them, replacing a row under the video.
    private func chapterMenu(current: Chapter) -> some View {
        Menu {
            ForEach(chapters, id: \.self) { chapter in
                Button {
                    player.seek(to: chapter.start)
                } label: {
                    if chapter == current {
                        Label(chapter.title, systemImage: "checkmark")
                    } else {
                        Text(chapter.title)
                    }
                    Text(chapter.start.clockText)
                }
            }
        } label: {
            HStack(spacing: 2) {
                Text(current.title).lineLimit(1)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.caption2.weight(.semibold))
            .frame(minHeight: 44, alignment: .bottom)
            .contentShape(.rect)
        }
        .accessibilityLabel("Chapter: \(current.title)")
    }
}

/// The LIVE sticker, at the same place on every live stream.
struct LiveTag: View {
    @ObservedObject var player: MpvPlayer
    /// Behind by less than this still counts as live: a short stall isn't worth a warning.
    static let lagTolerance: Double = 5

    private var isBehind: Bool { player.liveDelay >= Self.lagTolerance }

    var body: some View {
        // Dark and with the time it trails by, like YouTube's own tag once you fall behind.
        StickerLabel(
            text: isBehind ? "LIVE −\(player.liveDelay.clockText)" : "LIVE",
            fill: isBehind ? VideoStatus.dark : VideoStatus.liveRed,
            ink: .white,
            size: 16,
            style: .caption
        )
            .monospacedDigit()
            .fixedSize()
            .rotationEffect(.degrees(StickerLabel.tilt), anchor: .leading)
            .animation(.easeOut(duration: 0.2), value: isBehind)
            .accessibilityLabel(isBehind ? "Live, \(Int(player.liveDelay)) seconds behind. Double tap the right side to catch up." : "Live")
    }
}
