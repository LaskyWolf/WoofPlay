import SwiftUI

/// A cut-out drawing in a box of 100 by 100, painted from its first part to its last.
struct StickerArt {
    struct Part {
        let path: Path
        let color: Color
        /// Nil fills the path. Otherwise it's a line this thick.
        var width: CGFloat?
    }

    fileprivate static let edge: CGFloat = 16
    let parts: [Part]

    static let like = StickerArt(parts: [
        bar(4, 47, 27, 46, radius: 12, 0x3f7a0a),
        dot(17.5, 80, 4, 0xb8e986),
        bar(32, 41, 50, 52, radius: 18, 0x83cf1b),
        line("M49 55Q59 43 60 24", 0x83cf1b, 26),
        line("M68 50L84 50M68 66.5L86 66.5M66 83L82 83", 0x83cf1b, 19),
        line("M77 58.2L91 58.2M77 74.8L90 74.8", 0x57980c, 4.5),
        line("M54 38Q57 31 57 23", 0xd0f78f, 7),
    ])

    /// The like thumb turned upside down, in reds: one colour for each of its parts, in order.
    static let dislike = StickerArt(parts: zip(like.parts, [0x7d1a12, 0xf7b2a6, 0xe84a3a, 0xe84a3a, 0xe84a3a, 0xb02a1f, 0xffd0c8] as [UInt32]).map { part, color in
        let upsideDown = CGAffineTransform(translationX: 50, y: 50).rotated(by: .pi).translatedBy(x: -50, y: -50)
        return Part(path: part.path.applying(upsideDown), color: Color(hex: color), width: part.width)
    })

    static let clock = StickerArt(parts: [
        line("M27 81L20 90M73 81L80 90", 0xd18b00, 15),
        dot(50, 48, 44, 0xffbe0b),
        dot(50, 48, 29, 0xfffaf0),
        dot(50, 26, 2.75, 0xe0a100),
        dot(50, 70, 2.75, 0xe0a100),
        dot(28, 48, 2.75, 0xe0a100),
        dot(72, 48, 2.75, 0xe0a100),
        line("M50 34L50 48L61 55", 0x33260a, 8.5),
        line("M14 40Q19 22 36 15", 0xffe98f, 6),
    ])

    static let download = StickerArt(parts: [
        line("M15 66L15 74Q15 85 26 85L74 85Q85 85 85 74L85 66", 0x5b34c9, 20),
        line("M27 86L73 86", 0x8f6cf0, 5),
        bar(35, 8, 30, 40, radius: 9, 0xa884ff),
        fill("M24 39L76 39L50 62Z", 0xa884ff),
        line("M24 39L76 39L50 62Z", 0xa884ff, 14),
        line("M43 18L43 34", 0xdfd1ff, 6.5),
    ])

    static let bell = StickerArt(parts: [
        dot(50, 85, 13, 0xb9570a),
        line("M50 13L50 17", 0xffb02e, 14),
        fill("M50 14C28 14 22 30 22 45C22 58 17 62 13 68L87 68C83 62 78 58 78 45C78 30 72 14 50 14Z", 0xffb02e),
        line("M15 73L85 73", 0xe8841a, 16),
        line("M36 31Q32 38 32 48", 0xffe2a8, 7),
    ])

    static let search = StickerArt(parts: [
        line("M63 63L84 84", 0xe0453a, 15),
        dot(42, 42, 32, 0x2f7bff),
        dot(42, 42, 22, 0xd7ecff),
        line("M30 40Q31 30 40 28", 0xffffff, 5),
    ])

    static let pin = StickerArt(parts: [
        line("M50 58L50 90", 0x8a93a5, 6),
        fill("M33 12L67 12Q71 12 70 16L66 24L66 42Q79 48 78 60L22 60Q21 48 34 42L34 24L30 16Q29 12 33 12Z", 0xe0453a),
        line("M43 22L43 43", 0xff958b, 5),
    ])

    /// A plug pulled out of its socket.
    static let unplugged = StickerArt(parts: [
        line("M6 86Q10 68 24 64M94 14Q88 30 76 36", 0x5a6272, 7),
        leaning(bar(8, 34, 27, 32, radius: 8, 0xe0453a)),
        leaning(bar(34, 40, 13, 6, radius: 2, 0x8a93a5)),
        leaning(bar(34, 54, 13, 6, radius: 2, 0x8a93a5)),
        leaning(bar(65, 34, 27, 32, radius: 8, 0xff7a6e)),
        leaning(bar(62, 40, 8, 6, radius: 2, 0x5d120d)),
        leaning(bar(62, 54, 8, 6, radius: 2, 0x5d120d)),
    ])

    /// In its own colours, or all in one.
    fileprivate func draw(with brush: PupBrush, color: Color? = nil) {
        for part in parts {
            if let width = part.width {
                brush.line(part.path, color ?? part.color, width: width)
            } else {
                brush.fill(part.path, color ?? part.color)
            }
        }
    }

    static func fill(_ commands: String, _ color: UInt32) -> Part {
        Part(path: PupShape.path(commands), color: Color(hex: color))
    }

    static func line(_ commands: String, _ color: UInt32, _ width: CGFloat) -> Part {
        Part(path: PupShape.path(commands), color: Color(hex: color), width: width)
    }

    static func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: UInt32) -> Part {
        let box = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        return Part(path: Path(ellipseIn: box), color: Color(hex: color))
    }

    static func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat, _ color: UInt32) -> Part {
        let box = CGRect(x: x, y: y, width: width, height: height)
        return Part(path: Path(roundedRect: box, cornerRadius: radius), color: Color(hex: color))
    }

    /// Turns a part 38° to the left around the middle of the box.
    private static func leaning(_ part: Part) -> Part {
        let turn = CGAffineTransform(translationX: 50, y: 50)
            .rotated(by: -38 * .pi / 180)
            .translatedBy(x: -50, y: -50)
        return Part(path: part.path.applying(turn), color: part.color, width: part.width)
    }
}

extension GraphicsContext {
    /// Draws everything twice: first white and `edge` / 2 bigger all round, then in its own colours.
    func drawSticker(edge: CGFloat, _ draw: (PupBrush) -> Void) {
        draw(PupBrush(context: self, isEdge: true, edge: edge))
        draw(PupBrush(context: self))
    }

    func drawSticker(_ art: StickerArt) {
        drawSticker(edge: StickerArt.edge) { art.draw(with: $0) }
    }
}

extension View {
    /// The thin shadow keeps the white edge visible on a white page. The soft one lifts the sticker off it.
    func stickerShadow(isOn: Bool = true) -> some View {
        compositingGroup()
            .shadow(color: .black.opacity(isOn ? 0.27 : 0), radius: 1, y: 1)
            .shadow(color: .black.opacity(isOn ? 0.2 : 0), radius: 4, y: 3)
    }
}

/// A sticker that fills whatever square it gets.
struct Sticker: View {
    let art: StickerArt
    /// Only its shape in grey, like an empty place in a sticker album.
    var isMissing = false
    var missingColor = Color(.systemGray4)

    /// Room round the 100 by 100 drawing for its white edge. A Canvas cuts off what's outside it.
    private static let margin: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / (100 + Self.margin * 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: Self.margin, y: Self.margin)
            if isMissing {
                art.draw(with: PupBrush(context: context), color: missingColor)
            } else {
                context.drawSticker(art)
            }
        }
        .stickerShadow(isOn: !isMissing)
    }
}

/// A button's sticker, such as Like or Watch Later: its empty place until it's chosen, then it bounces in.
struct VoteSticker: View {
    let art: StickerArt
    let isOn: Bool
    /// Stronger than an album's empty place, so it still reads as a button.
    var emptyColor = Color(.systemGray3)
    /// One size wherever these buttons appear.
    static let size: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return isOn ? .spring(duration: 0.45, bounce: 0.55) : .easeOut(duration: 0.2)
    }

    var body: some View {
        ZStack {
            Sticker(art: art, isMissing: true, missingColor: emptyColor)
            Sticker(art: art)
                .scaleEffect(isOn || reduceMotion ? 1 : 0.3)
                .rotationEffect(.degrees(isOn || reduceMotion ? 0 : -20))
                .opacity(isOn ? 1 : 0)
        }
        .animation(animation, value: isOn)
        .accessibilityHidden(true)
    }
}

/// A word on a coloured sticker with a white edge.
struct StickerLabel: View {
    let text: String
    var fill = Color.white
    var ink = Color(hex: 0x1a1b20)
    let size: CGFloat
    let style: Font.TextStyle

    /// How far one leans when it's stuck on a cover or the player, in degrees.
    static let tilt = -6.0
    /// On channel pictures they lean both ways, as if stuck on by hand.
    private static let mixedTilts: [Double] = [-8, 5, -4, 8, -6, 3, -3, 6]

    /// The same ID always leans the same way, so a sticker doesn't move while scrolling or between launches
    /// (`hashValue` changes per launch).
    static func mixedTilt(for id: String) -> Double {
        let sum = id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return mixedTilts[sum % mixedTilts.count]
    }

    var body: some View {
        Text(text)
            .font(.bricolage(size, relativeTo: style))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, size * 0.45)
            .padding(.vertical, size * 0.1)
            .background(fill, in: .rect(cornerRadius: size * 0.45, style: .continuous))
            .padding(size * 0.2)
            .background(.white, in: .rect(cornerRadius: size * 0.65, style: .continuous))
            .stickerShadow()
            // It sits on small things, such as covers, so it can only grow a little.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// An empty page's title under the pup and a sticker that goes with the page. It's the label of a `ContentUnavailableView`.
struct PupLabel: View {
    enum Page {
        case downloads, search, notifications, error
    }

    let title: String
    let page: Page
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private static let size = CGSize(width: 230, height: 172)
    /// Landscape has little height.
    private static let landscapeScale: CGFloat = 0.6

    var body: some View {
        let scale: CGFloat = verticalSizeClass == .compact ? Self.landscapeScale : 1
        VStack(spacing: Layout.rowSpacing) {
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                draw(in: context)
            }
            .frame(width: Self.size.width * scale, height: Self.size.height * scale)
            .stickerShadow()
            .accessibilityHidden(true)
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
        }
    }

    private func draw(in context: GraphicsContext) {
        switch page {
        case .downloads: drawFace(isSad: false, beside: .download, in: context)
        case .search: drawFace(isSad: false, beside: .search, in: context)
        case .error: drawFace(isSad: true, beside: .unplugged, in: context)
        case .notifications: drawAsleep(in: context)
        }
    }

    private func drawFace(isSad: Bool, beside art: StickerArt, in context: GraphicsContext) {
        var pup = context
        pup.translateBy(x: 97, y: 114)
        pup.scaleBy(x: 2.63, y: 2.63)
        pup.drawSticker(edge: PupBrush.pupEdge) { $0.drawFrontFace(isSad: isSad) }

        var sticker = context
        sticker.translateBy(x: 172, y: 114)
        sticker.rotate(by: .degrees(9))
        sticker.scaleBy(x: 0.83, y: 0.83)
        sticker.translateBy(x: -50, y: -50)
        sticker.drawSticker(art)
    }

    /// The bell hangs from the collar, where the tag usually is.
    private func drawAsleep(in context: GraphicsContext) {
        var pup = context
        pup.translateBy(x: -2, y: -8)
        pup.scaleBy(x: 1.86, y: 1.86)
        pup.drawSticker(edge: PupBrush.pupEdge) { $0.drawAsleep(hasTag: false) }
        pup.translateBy(x: 75, y: 62)
        pup.scaleBy(x: 0.21, y: 0.21)
        pup.drawSticker(.bell)
    }
}
