import SwiftUI

/// Signal Catch, the game on Explore while offline: drag the pup to catch falling Wi-Fi bars and dodge clouds.
/// 100 points in 30 seconds wins a bone and a lick on the screen; anything less, and the pup sobs.
struct SignalCatchCard: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var game = SignalCatchGame()
    @State private var isVisible = false

    /// The field stretches to fill the page; below this it's too short to see things fall.
    private static let minFieldHeight: CGFloat = 220
    private static let radius: CGFloat = 18
    private static let space = "signalCatch"
    /// How far past the card's top and right edges the confetti can fly.
    private static let confettiRoom = CGSize(width: Layout.screenPadding, height: 300)

    var body: some View {
        TimelineView(.animation(paused: !isVisible)) { timeline in
            let time = game.advance(to: timeline.date)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    hud
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, Layout.chipSpacing)
                field(time: time)
            }
            .background(Color(.systemGray6))
            .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
            .coordinateSpace(.named(Self.space))
            // After the clip, so the confetti can fly out of the card.
            .overlay { confetti(time: time) }
        }
        // The clouds and the ground are drawn for a dark card.
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, Layout.screenPadding)
        .padding(.bottom, Layout.sectionGap)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
    }

    private var header: some View {
        HStack {
            Text("Signal Catch")
                .font(.title2.weight(.heavy))
            Spacer()
            Text("Best \(game.best)")
                .font(.body)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                BoneShape().fill(.primary).frame(width: 20, height: 20)
                Text("\(game.bones)").font(.headline)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(game.bones) bones")
        }
        .monospacedDigit()
    }

    private var hud: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(Color(.systemGray4))
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(settings.accentColor)
                            .frame(width: proxy.size.width * game.meter)
                    }
                }
                .frame(height: 10)
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .named(Self.space))
                    return CGPoint(x: frame.maxX, y: frame.midY)
                } action: { game.confettiOrigin = $0 }
            if game.multiplier > 1 {
                Text("×\(game.multiplier)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(settings.accentColor)
            }
            Text("\(game.score)")
                .font(.headline.weight(.heavy))
            Text("\(Int(game.timeLeft.rounded(.up)))s")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(game.score) of \(SignalCatchGame.goal) points, \(Int(game.timeLeft.rounded(.up))) seconds left")
    }

    private func field(time: Double) -> some View {
        Canvas { context, size in
            game.size = size
            game.draw(in: context, time: time, accent: settings.accentColor)
        }
        .frame(minHeight: Self.minFieldHeight, maxHeight: .infinity)
        // Only while playing, so a swipe on the field still scrolls the page otherwise.
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { game.aim(at: $0.location.x) },
            including: game.state == .play ? .all : .subviews
        )
        .accessibilityLabel("Drag left and right to move the pup")
        .overlay {
            if game.state == .idle || game.showsResult {
                result.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: game.showsResult)
    }

    private var result: some View {
        VStack(spacing: 6) {
            switch game.state {
            case .win:
                Text("Full signal!").font(.system(size: 42, weight: .heavy))
                HStack(spacing: 6) {
                    BoneShape().fill(.primary).frame(width: 20, height: 20)
                    Text("+1 bone")
                }
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(.systemGray4), in: .capsule)
                Text("\(game.score) points. Good dog.")
                    .foregroundStyle(.secondary)
            case .lose:
                Text("\(game.score)").font(.system(size: 42, weight: .heavy)).monospacedDigit()
                Text("\(SignalCatchGame.goal - game.score) more for full signal. The pup believes in you.")
                    .foregroundStyle(.secondary)
            default:
                Text("No signal?").font(.system(size: 42, weight: .heavy))
                Text("Help the pup sniff some out. Drag to move, catch the bars, dodge the clouds.")
                    .foregroundStyle(.secondary)
            }
            Button { game.start() } label: {
                Label(game.state == .idle ? "Play" : "Play Again", systemImage: "play.fill")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(settings.accentColor)
            .padding(.top, 6)
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 250)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect)
    }

    /// Bigger than the card by `confettiRoom` above and to the right. It uses `time`, so it redraws every frame.
    private func confetti(time: Double) -> some View {
        Canvas { context, _ in
            _ = time
            context.translateBy(x: 0, y: Self.confettiRoom.height)
            game.drawConfetti(in: context, accent: settings.accentColor)
        }
        .padding(.top, -Self.confettiRoom.height)
        .padding(.trailing, -Self.confettiRoom.width)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The bone on the reward and the bone counter: a bar with two knobs at each end.
private struct BoneShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 6.5 * unit, y: 6.5 * unit))
        path.addLine(to: CGPoint(x: 17.5 * unit, y: 17.5 * unit))
        path = path.strokedPath(StrokeStyle(lineWidth: 4.4 * unit, lineCap: .butt))
        for (x, y) in [(4.8, 7.6), (7.6, 4.8), (16.4, 19.2), (19.2, 16.4)] {
            path.addEllipse(in: CGRect(x: (x - 2.6) * unit, y: (y - 2.6) * unit, width: 5.2 * unit, height: 5.2 * unit))
        }
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
