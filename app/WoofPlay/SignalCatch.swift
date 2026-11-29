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
        .background(.ultraThinMaterial)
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

/// The game's state. Not observed: the card's timeline redraws every frame and reads it directly.
final class SignalCatchGame {
    enum Phase { case idle, play, win, lose }

    private struct Item { var x, y, speed, wobble: Double; var isCloud: Bool; var bars: Int; var isDone = false }
    private struct Pop { var x, y, life: Double; var text: String; var isBad = false; var isBig = false }
    private struct Piece { var x, y, vx, vy, spin, angle, width, height, life: Double; var color: Int }
    private struct Smear { var points: [CGPoint]; var born: Double }

    /// Seconds per run, and points for a full signal meter.
    static let round = 30.0
    static let goal = 100
    /// Every 5 catches in a row add ×1, up to ×3.
    private static let streakStep = 5
    private static let maxMultiplier = 3
    /// How long each ending plays before the result card.
    private static let winTime = 3.4
    private static let loseTime = 2.2
    /// How much bigger than the mockup's 280 pt field the drawings are.
    private static let artScale = 1.45
    /// How wide the pup catches, and how high above the ground.
    private static let pupWidth = 73.6 * artScale
    private static let catchHeight = 46 * artScale - 8
    /// Fits the pup, 114 units wide, to what it catches.
    private static let pupScale = pupWidth / 114
    /// The pup grows to this when it loses.
    private static let losingScale = pupScale * 1.5
    /// Where the pup meets the ground, in its own units: under its middle, standing and asleep.
    private static let standing = CGPoint(x: 60, y: 71)
    private static let sleeping = CGPoint(x: 63, y: 74)
    /// How far the middle of the standing pup's head is above that point, from the side and from the front.
    private static let headAbove = 49 * pupScale
    private static let groundHeight = 6.0
    /// How fast its legs swing.
    private static let trotSpeed = 14.0
    /// How long a cloud leaves it dizzy.
    private static let stunTime = 0.7
    /// How long it takes to reach the middle when it loses, before it cries.
    private static let settleTime = 0.5
    /// The mockup's field height; things fall at the same pace on any field.
    private static let baseHeight = 280.0
    /// How long the winning pup takes to turn to the screen, and to its side again at the end.
    private static let turnTime = 0.2
    /// How long it takes to rush up to the screen once it has turned, and when it starts to back away.
    private static let rushTime = 0.45
    private static let leavesAt = 2.45
    /// How far its tail turns in up close, in degrees: right behind its body.
    private static let tuckedTail = 30.0
    /// Seconds into the win, when each lick starts, and how long it lasts.
    private static let licks = [0.8, 1.5]
    private static let lickTime = 0.55
    /// Before each lick the head tilts, to one side and then the other, and straightens after it.
    private static let tilt = 0.2
    private static let tiltIn = 0.3
    private static let tiltOut = 0.25
    private static let bestKey = "signalCatch.best"
    private static let bonesKey = "signalCatch.bones"

    private(set) var state = Phase.idle
    private(set) var score = 0
    private(set) var timeLeft = round
    private(set) var showsResult = false
    /// How full the meter looks, 0 to 1: it slides toward the score instead of jumping.
    private(set) var meter = 0.0
    private(set) var best = UserDefaults.standard.integer(forKey: bestKey)
    private(set) var bones = UserDefaults.standard.integer(forKey: bonesKey)
    var size = CGSize.zero
    private var width: Double { size.width }
    private var height: Double { size.height }
    /// The meter's right end, in the card's coordinates: where the confetti pops out.
    var confettiOrigin = CGPoint.zero

    private var ground: Double { height - Self.groundHeight }

    private var pupX = 0.0, targetX = 0.0
    /// 1 to the right, the way it's drawn, or -1 to the left. It keeps looking the way it last ran.
    private var facing = 1.0
    /// From 0 when it stands still to 1 when it runs.
    private var run = 0.0
    private var items: [Item] = [], pops: [Pop] = [], confetti: [Piece] = [], smears: [Smear?] = []
    private var streak = 0, ending = 0.0, stun = 0.0, spawnIn = 0.0
    private var reached = false
    private var last: Date?

    var multiplier: Int { min(Self.maxMultiplier, 1 + streak / Self.streakStep) }

    func start() {
        state = .play
        score = 0; timeLeft = Self.round; streak = 0; stun = 0; spawnIn = 0
        items = []; pops = []; smears = []; confetti = []
        reached = false; showsResult = false; meter = 0
    }

    /// The pup follows the finger, a little behind it.
    func aim(at x: Double) {
        targetX = min(max(x, Self.pupWidth / 2), width - Self.pupWidth / 2)
    }

    /// Moves the game to `date` and returns the time the drawing animates with.
    func advance(to date: Date) -> Double {
        let dt = last.map { min(0.05, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        if width > 0 {
            if pupX == 0 { pupX = width / 2; targetX = pupX }
            update(dt)
        }
        return date.timeIntervalSinceReferenceDate
    }

    private func update(_ dt: Double) {
        pupX += (targetX - pupX) * min(1, dt * (stun > 0 ? 4 : 14))
        meter += (min(1, Double(score) / Double(Self.goal)) - meter) * min(1, dt * 10)
        stun = max(0, stun - dt)
        let isChasing = state == .play && abs(targetX - pupX) > 2
        if isChasing { facing = targetX > pupX ? 1 : -1 }
        let isSettling = state == .lose && ending < Self.settleTime
        let newRun = isChasing || isSettling ? 1.0 : 0.0
        run += (newRun - run) * min(1, dt * 14)
        switch state {
        case .play:
            timeLeft -= dt
            spawnIn -= dt
            if spawnIn <= 0 { spawn() }
            let catchY = ground - Self.catchHeight
            for index in items.indices {
                items[index].y += items[index].speed * dt
                let item = items[index]
                guard !item.isDone, item.y > catchY, item.y < height - 10, abs(item.x - pupX) < Self.pupWidth / 2 + 6 else { continue }
                items[index].isDone = true
                if item.isCloud {
                    stun = Self.stunTime; timeLeft -= 2; streak = 0
                    pops.append(Pop(x: item.x, y: catchY, life: 1, text: "−2s", isBad: true))
                } else {
                    let points = item.bars * multiplier
                    score += points; streak += 1
                    pops.append(Pop(x: item.x, y: catchY, life: 1, text: "+\(points)"))
                    if !reached, score >= Self.goal {
                        reached = true
                        burst()
                        pops.append(Pop(x: width / 2, y: height * 0.4, life: 1.6, text: "Full signal!", isBig: true))
                    }
                }
            }
            items.removeAll { $0.isDone || $0.y > height + 30 * Self.artScale }
            if timeLeft <= 0 { timeLeft = 0; end() }
        case .win, .lose:
            ending += dt
            if !showsResult, ending > (state == .win ? Self.winTime : Self.loseTime) { showsResult = true }
        case .idle:
            break
        }
        for index in confetti.indices {
            confetti[index].vy += 520 * dt
            confetti[index].vx *= 1 - dt * 0.8
            confetti[index].x += confetti[index].vx * dt
            confetti[index].y += confetti[index].vy * dt
            confetti[index].angle += confetti[index].spin * dt
            confetti[index].life -= dt
        }
        confetti.removeAll { $0.life <= 0 || $0.y > height + 200 }
        for index in pops.indices {
            pops[index].life -= dt * (pops[index].isBig ? 0.7 : 1.4)
            pops[index].y -= dt * 40
        }
        pops.removeAll { $0.life <= 0 }
    }

    /// A full meter wins a bone and a big lick; anything less, the pup sobs.
    private func end() {
        state = score >= Self.goal ? .win : .lose
        ending = 0
        items = []
        // It trots to the middle when it loses.
        if state == .lose { facing = pupX > width / 2 ? -1 : 1 }
        if score > best {
            best = score
            UserDefaults.standard.set(best, forKey: Self.bestKey)
        }
        if state == .win {
            bones += 1
            UserDefaults.standard.set(bones, forKey: Self.bonesKey)
        }
    }

    /// The longer the run, the faster things fall and the more clouds there are.
    private func spawn() {
        let progress = 1 - timeLeft / Self.round
        let margin = 20 * Self.artScale
        items.append(Item(
            x: margin + Double.random(in: 0...1) * (width - margin * 2), y: -margin,
            speed: (120 + progress * 140 + Double.random(in: 0...40)) * height / Self.baseHeight, wobble: Double.random(in: 0...6),
            isCloud: Double.random(in: 0...1) < 0.18 + progress * 0.2, bars: Int.random(in: 1...3)
        ))
        spawnIn = 0.45 - progress * 0.2
    }

    /// Confetti out of the meter's right end, fanning from up-left to right; most pieces go up and right.
    private func burst() {
        for index in 0..<120 {
            let angle = -Double.pi * (0.02 + pow(Double.random(in: 0...1), 1.4) * 0.8)
            let speed = Double.random(in: 200...500)
            confetti.append(Piece(
                x: confettiOrigin.x, y: confettiOrigin.y, vx: cos(angle) * speed, vy: sin(angle) * speed,
                spin: .random(in: -6...6), angle: .random(in: 0...6), width: .random(in: 4...8), height: .random(in: 7...12),
                life: .random(in: 2.2...3.2), color: index % Self.confettiColors.count
            ))
        }
    }

    // MARK: Drawing

    private static let grey = Color(hex: 0x98989f)
    /// nil is the accent.
    private static let confettiColors: [Color?] = [nil, Color(hex: 0xffd60a), Color(hex: 0x30d158), Color(hex: 0xff9f0a), Color(hex: 0xf2f2f7), Color(hex: 0xbf5af2)]

    func draw(in context: GraphicsContext, time: Double, accent: Color) {
        context.fill(Path(CGRect(x: 0, y: ground, width: width, height: Self.groundHeight)), with: .color(Color(hex: 0x2c2c2e)))
        for item in items {
            if item.isCloud {
                drawCloud(in: context, x: item.x, y: item.y)
            } else {
                drawWifi(in: context, x: item.x, y: item.y, bars: item.bars, tilt: sin(time * 4 + item.wobble) * 0.12, accent: accent)
            }
        }
        switch state {
        case .win: drawWin(in: context, time: time)
        case .lose: drawLose(in: context, time: time)
        case .play: drawPlaying(in: context, time: time)
        case .idle:
            // Breathes in time with the title's pup.
            let breath = 1.03 - 0.03 * cos(time * .pi * 2 / SleepingPup.zCycle)
            pupBrush(in: context, at: pupX, on: Self.sleeping, stretch: breath).drawAsleep()
        }
        for pop in pops {
            var popContext = context
            popContext.opacity = min(1, pop.life)
            let color = pop.isBad ? Self.grey : pop.isBig ? .white : accent
            popContext.draw(
                Text(pop.text).font(.system(size: pop.isBig ? 40 : 22, weight: .heavy)).foregroundStyle(color),
                at: CGPoint(x: pop.x, y: pop.y), anchor: .bottom
            )
        }
    }

    func drawConfetti(in context: GraphicsContext, accent: Color) {
        for piece in confetti {
            var pieceContext = context
            pieceContext.opacity = min(1, piece.life)
            pieceContext.translateBy(x: piece.x, y: piece.y)
            pieceContext.rotate(by: .radians(piece.angle))
            pieceContext.scaleBy(x: 1, y: cos(piece.angle * 1.7))
            let rect = CGRect(x: -piece.width / 2, y: -piece.height / 2, width: piece.width, height: piece.height)
            pieceContext.fill(Path(rect), with: .color(Self.confettiColors[piece.color] ?? accent))
        }
    }

    /// A Wi-Fi symbol: a dot and up to three arcs, lit by how many points it's worth.
    private func drawWifi(in base: GraphicsContext, x: Double, y: Double, bars: Int, tilt: Double, accent: Color) {
        var context = base
        context.translateBy(x: x, y: y)
        context.scaleBy(x: Self.artScale, y: Self.artScale)
        context.rotate(by: .radians(tilt))
        for bar in 1...3 {
            var arc = Path()
            arc.addArc(center: CGPoint(x: 0, y: 8), radius: Double(bar) * 6.5, startAngle: .radians(.pi * 1.25), endAngle: .radians(.pi * 1.75), clockwise: false)
            context.stroke(arc, with: .color(bar <= bars ? accent : Self.grey.opacity(0.3)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        }
        context.fill(circle(0, 8, 2.6), with: .color(accent))
    }

    /// A grey cloud with a slash: no signal.
    private func drawCloud(in base: GraphicsContext, x: Double, y: Double) {
        var context = base
        context.translateBy(x: x, y: y)
        context.scaleBy(x: Self.artScale, y: Self.artScale)
        var cloud = circle(-9, 2, 8)
        cloud.addPath(circle(0, -3, 10))
        cloud.addPath(circle(10, 2, 8))
        cloud.addRect(CGRect(x: -17, y: 2, width: 35, height: 8))
        context.fill(cloud, with: .color(Color(hex: 0x48484a)))
        context.stroke(line(-8, 9, 8, -7), with: .color(Self.grey), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
    }

    /// Draws in the pup's own units, with `foot` on the ground at `x`. `stretch` makes it taller from the ground up,
    /// and `squeeze` makes it narrower.
    private func pupBrush(
        in base: GraphicsContext, at x: Double, on foot: CGPoint = SignalCatchGame.standing,
        scale: Double = SignalCatchGame.pupScale, stretch: Double = 1, squeeze: Double = 1
    ) -> PupBrush {
        var context = base
        context.translateBy(x: x, y: ground)
        context.scaleBy(x: scale * facing * squeeze, y: scale * stretch)
        context.translateBy(x: -foot.x, y: -foot.y)
        return PupBrush(context: context)
    }

    /// Its tail wags, and while it runs its legs swing and its ears flap behind it. A cloud folds its ears and crosses its eye.
    private func awake(at time: Double) -> PupStance {
        let step = time * Self.trotSpeed
        let flap = run * (8 * cos(step * 2) - 12)
        var stance = PupStance()
        stance.tail = PupStance.wag(at: time, isFast: true)
        stance.legSwing = 22 * run * cos(step)
        // Dizziness comes and goes quickly.
        let dizzy = min(1, (Self.stunTime - stun) / 0.1, stun / 0.15)
        stance.head.nearEar = lerp(flap, -50, dizzy)
        stance.head.farEar = lerp(flap, -40, dizzy)
        if stun > 0 { stance.head.eye = .dizzy }
        return stance
    }

    /// Catching: it bounces as it trots, and stars circle over its head while it's dizzy.
    private func drawPlaying(in context: GraphicsContext, time: Double) {
        let bounce = 3 * run * pow(sin(time * Self.trotSpeed), 2)
        let brush = pupBrush(in: context, at: pupX).moved(x: 0, y: -bounce)
        brush.draw(awake(at: time))
        guard stun > 0 else { return }
        for index in 0..<3 {
            let angle = time * 6 + Double(index) * 2.1
            brush.context.draw(
                Text("✦").font(.system(size: 16, weight: .bold)).foregroundStyle(Self.grey),
                at: CGPoint(x: 88 + cos(angle) * 18, y: 1 + sin(angle) * 4)
            )
        }
    }

    /// Lost: the pup trots to the middle, then droops and sobs, its tears dripping into a growing puddle.
    private func drawLose(in context: GraphicsContext, time: Double) {
        let settle = ease(ending / Self.settleTime)
        let sadness = ease((ending - Self.settleTime) / 0.3)
        // A sob: three quick hiccups, then a pause.
        let sobPhase = time.truncatingRemainder(dividingBy: 1.6) / 1.6
        let sob = sobPhase < 0.45 ? abs(sin(sobPhase / 0.45 * .pi * 3)) * sadness : 0
        let brush = pupBrush(
            in: context, at: lerp(pupX, width / 2, settle),
            scale: lerp(Self.pupScale, Self.losingScale, settle), stretch: 1 + 0.03 * sob
        )
        let puddle = min(1, ending / 2)
        let water = Color(red: 120 / 255, green: 170 / 255, blue: 1, opacity: 0.18 * puddle)
        brush.oval(112, Self.standing.y, 8 + 26 * puddle, 3 + 2 * puddle, water)

        var stance = awake(at: time)
        stance.sadden(by: sadness)
        stance.headDrop += 2 * sob
        if sadness > 0 { stance.head.eye = .shut }
        brush.draw(stance)
        guard sadness >= 1 else { return }
        // Tears, falling from the eye at their own pace, over the snout and into the puddle
        for index in 0..<3 {
            let t = (time + Double(index) * 0.45).truncatingRemainder(dividingBy: 1.35) / 1.35
            let x = 99 + t * 14, y = 30 + t * t * 40
            var tear = Path()
            tear.move(to: CGPoint(x: x, y: y - 6))
            tear.addQuadCurve(to: CGPoint(x: x, y: y + 3), control: CGPoint(x: x + 4, y: y))
            tear.addQuadCurve(to: CGPoint(x: x, y: y - 6), control: CGPoint(x: x - 4, y: y))
            var tearContext = brush.context
            tearContext.opacity = 1 - t * 0.6
            tearContext.fill(tear, with: .color(Color(hex: 0x8fc1ff)))
        }
    }

    /// Won: the pup turns and rushes up to the screen, its face filling the card, panting with its tongue out of a closed
    /// :3 mouth. Each lick flips the tongue up to the nose and back, leaving a shiny streak on the glass.
    /// Then it backs away to the middle and turns to its side.
    private func drawWin(in context: GraphicsContext, time: Double) {
        let t = ending
        var stance = awake(at: time)
        stance.head.mouth = 1
        // From 0, seen from the side, to 1, from the front. It's narrowest halfway, where the two drawings swap.
        // Never quite 0 wide: a drawing can't be scaled to nothing.
        let turn = max(0, min(1, t / Self.turnTime, (Self.winTime - t) / Self.turnTime))
        let squeeze = max(0.05, abs(cos(turn * .pi)))
        guard turn > 0.5 else {
            pupBrush(in: context, at: t < Self.leavesAt ? pupX : width / 2, squeeze: squeeze).draw(stance)
            drawSmears(in: context, time: time)
            return
        }
        // Fills the card, with room for the ears.
        let fullScale = min(width / 45, height / 41)
        let homeX = width / 2, homeY = height * 0.64
        let headY = ground - Self.headAbove
        // How close it is: 0 standing on the ground, 1 at the screen
        let rush = ease((t - Self.turnTime) / Self.rushTime)
        let near = rush * (1 - ease((t - Self.leavesAt) / (Self.winTime - Self.turnTime - Self.leavesAt)))
        let startX = t < Self.leavesAt ? pupX : homeX
        let centre = CGPoint(x: lerp(startX, homeX, near), y: lerp(headY, homeY, near))
        let scale = lerp(Self.pupScale, fullScale, near)

        // flip: 0 hanging, 1 flipped up with the tip at the nose
        var flip = 0.0, lick = -1
        for (index, start) in Self.licks.enumerated() {
            let k = (t - start) / Self.lickTime
            if k >= 0, k <= 1 { flip = sin(k * .pi); lick = index }
        }
        var tilt = 0.0
        for (index, start) in Self.licks.enumerated() {
            let lean = ease((t - start + Self.tiltIn) / Self.tiltIn) * (1 - ease((t - start - Self.lickTime) / Self.tiltOut))
            tilt += (index.isMultiple(of: 2) ? 1 : -1) * Self.tilt * lean
        }
        // The tongue tip, turned with the head
        let reach = (11 + lerp(Self.mouthY + Self.tongueDrop, Self.tuckY, flip)) * scale
        let tip = CGPoint(x: centre.x - sin(tilt) * reach, y: centre.y + cos(tilt) * reach)
        if lick >= 0, flip > 0.2 {
            while smears.count <= lick { smears.append(nil) }
            if smears[lick] == nil { smears[lick] = Smear(points: [], born: time) }
            smears[lick]?.points.append(tip)
            smears[lick]?.born = time
        }

        var front = context
        front.translateBy(x: centre.x, y: centre.y)
        front.scaleBy(x: scale * squeeze, y: scale)
        // Only the head tilts. The tail shows on the side it was on before the turn. It stops wagging and tucks in on the way
        // to the screen: up close, where it joins the body is off the card, so swung out it would look loose.
        let tail = lerp(stance.tail, Self.tuckedTail, min(1, near * 4))
        var body = front
        body.scaleBy(x: facing, y: 1)
        body.translateBy(x: 0, y: 11)
        PupBrush(context: body).drawFrontBody(tail: tail)

        var face = front
        let push = 1 + flip * 0.05                      // each lick pushes the face into the glass a little
        face.rotate(by: .radians(tilt))
        face.scaleBy(x: push, y: push)
        face.translateBy(x: 0, y: 11)
        let brush = PupBrush(context: face)
        // Each lick squeezes its eyes shut and leans its ears out.
        brush.drawFrontHead(eye: flip > 0.1 ? .smiling : .open, earTurn: 6 * flip)
        for x in [-11.4, 11.4] {
            // Full red cheeks with /// on them
            let y = -8.6
            brush.oval(x, y, 2.3, 1.5, Color(hex: 0xff7f8f))
            var hatch = Path()
            for dx in [-1.0, 0, 1] {
                hatch.addPath(line(x + dx - 0.35, y + 0.7, x + dx + 0.35, y - 0.7))
            }
            brush.line(hatch, Color(hex: 0xd63052), width: 0.36)
        }
        drawMouthAndTongue(with: brush, flip: flip, time: time)
        // On top, so the tongue's tip tucks under it
        brush.oval(0, -8.7, 3.6, 2.6, PupShape.nose)
        drawSmears(in: context, time: time)
    }

    /// Where the two curves of the mouth meet, how far the tongue hangs below them, and how high its tip goes in a lick.
    private static let mouthY = -3.2
    private static let tongueDrop = 5.4
    private static let tuckY = -6.6

    /// A closed :3 mouth in the front view's units, the tongue hanging from under it, or flipped up over it to the nose.
    private func drawMouthAndTongue(with brush: PupBrush, flip: Double, time: Double) {
        let face = brush.context
        let mouthY = Self.mouthY, width = 4.6, crease = 0.45
        // Hanging, panting a little; it pulls in as it flips up.
        let drop = (Self.tongueDrop + sin(time * 11) * 0.55) * (1 - flip)
        let tipY = mouthY + max(drop, width / 2)

        // Only the part below the two curves of the :3 shows, so its root sits behind the mouth.
        var hanging = face
        hanging.clip(to: PupShape.belowFrontMouth)
        let tongue = UnevenRoundedRectangle(
            topLeadingRadius: width * 0.15, bottomLeadingRadius: width / 2, bottomTrailingRadius: width / 2, topTrailingRadius: width * 0.15
        ).path(in: CGRect(x: -width / 2, y: mouthY - 0.9, width: width, height: tipY - mouthY + 0.9))
        hanging.fill(tongue, with: .linearGradient(
            Gradient(stops: [.init(color: Color(hex: 0xc8445c), location: 0), .init(color: PupShape.tongue, location: 0.45)]),
            startPoint: CGPoint(x: 0, y: mouthY), endPoint: CGPoint(x: 0, y: tipY)
        ))
        PupBrush(context: hanging).line(line(0, mouthY + 1, 0, lerp(mouthY, tipY, 0.7)), Color(hex: 0xc8465f, opacity: 0.55), width: crease)

        brush.line(PupShape.frontMouth, PupShape.nose, width: 1.4)

        guard flip > 0.03 else { return }
        // Flipped: in front of the :3, rising to the nose and widening until it hides both curves, darker underside showing.
        let flippedWidth = lerp(width, 12.6, flip)
        let top = lerp(mouthY, Self.tuckY, flip), bottom = mouthY + lerp(1.6, 2.4, flip)
        let height = bottom - top
        face.fill(
            Path(roundedRect: CGRect(x: -flippedWidth / 2, y: top, width: flippedWidth, height: height), cornerRadius: min(flippedWidth, height) / 2),
            with: .linearGradient(Gradient(colors: [Color(hex: 0xd9445f), PupShape.tongue]), startPoint: CGPoint(x: 0, y: bottom), endPoint: CGPoint(x: 0, y: top))
        )
        brush.line(line(0, bottom - 0.9, 0, lerp(bottom, top, 0.7)), Color(hex: 0xaa2846, opacity: 0.5), width: crease)
    }

    /// The streak each lick leaves on the glass: a faint wet band along the tongue tip's path, with a shine line.
    private func drawSmears(in context: GraphicsContext, time: Double) {
        for smear in smears.compactMap({ $0 }) where smear.points.count > 1 {
            let fade = max(0, 1 - (time - smear.born) / 1.8)
            guard fade > 0 else { continue }
            var band = Path()
            band.addLines(smear.points)
            context.stroke(band, with: .color(Color(red: 220 / 255, green: 235 / 255, blue: 1, opacity: 0.14 * fade)), style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round))
            context.stroke(band.offsetBy(dx: -6, dy: -5), with: .color(.white.opacity(0.55 * fade)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func ease(_ t: Double) -> Double { 1 - pow(1 - min(1, max(0, t)), 3) }
private func circle(_ x: Double, _ y: Double, _ radius: Double) -> Path { ellipse(x, y, radius, radius) }
private func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> Path {
    Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
}
private func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: x1, y: y1))
    path.addLine(to: CGPoint(x: x2, y: y2))
    return path
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}
