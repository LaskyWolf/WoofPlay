import SwiftUI
import SwiftyTube

/// The first start: hello, the sync code on the pup's name tag, then signing in.
/// Anyone who already finished with the code, and then signed out, starts at the sign-in.
struct WelcomeView: View {
    enum Step {
        case welcome, code, existing, signIn
    }

    /// A run-through from Diagnostics. Its code is the real one, which it makes if there isn't one yet.
    /// The rest is pretend: entering a code or signing in must not change the saved code, the accounts or the saved progress.
    let isTest: Bool
    let onFinish: () -> Void

    @EnvironmentObject private var session: Session
    @ObservedObject private var twitch = TwitchAccount.shared
    @Environment(\.colorScheme) private var colorScheme
    /// The steps so far, so Back returns to the one before. The last one is on screen.
    @State private var steps: [Step]
    @State private var panelHeight: CGFloat = 0

    @State private var isMaking = false
    @State private var makeError: SyncError?
    @State private var isSaving = false
    @State private var isSaved = false
    @State private var isCopied = false
    @State private var confirmsLater = false
    @State private var asksForCode = false

    @State private var entry = ""
    @State private var isChecking = false
    @State private var entryError: String?

    @State private var isAddingGoogle = false
    @State private var isAddingTwitch = false
    @State private var signInFailed = false

    @State private var hasTestGoogle = false
    @State private var hasTestTwitch = false

    @AccessibilityFocusState private var isTitleFocused: Bool

    private static let isCodeDoneKey = "welcomeCodeDone"
    private static let testDelay = Duration.seconds(1)
    /// The back button's height, kept free above the text when it fills the screen.
    private static let topBar: CGFloat = 52

    init(isTest: Bool = false, onFinish: @escaping () -> Void) {
        self.isTest = isTest
        self.onFinish = onFinish
        let isCodeDone = !isTest && UserDefaults.standard.bool(forKey: Self.isCodeDoneKey)
        _steps = State(initialValue: [isCodeDone ? .signIn : .welcome])
    }

    private var step: Step { steps.last ?? .welcome }
    private var look: WelcomeLook { colorScheme == .dark ? .dark : .light }
    private var code: String? { SyncAccount.shared.code }
    private var isKept: Bool { isSaved || isCopied }
    private var hasGoogle: Bool { isTest ? hasTestGoogle : session.isSignedIn }
    private var hasTwitch: Bool { isTest ? hasTestTwitch : twitch.isSignedIn }
    private var isOffline: Bool { makeError == .noAnswer && Connectivity.shared.isOffline }

    private var pose: PupPose {
        switch step {
        case .welcome: .wag
        case .code: code == nil && makeError != nil ? .sad : isKept ? .happy : .idle
        case .existing: .idle
        case .signIn: hasGoogle ? .happy : .idle
        }
    }

    private var tag: PupTag.Content {
        guard step == .code else { return .paw }
        if let code { return .code(code) }
        return makeError == nil ? .making : .missing
    }

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                panel
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                    .padding(.top, Self.topBar)
                    .frame(maxWidth: .infinity, minHeight: screen.size.height, alignment: .bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(alignment: .top) {
                WelcomeScene(
                    step: step,
                    pose: pose,
                    tag: tag,
                    isStamped: step == .code && isKept,
                    room: CGSize(width: screen.size.width, height: screen.size.height - panelHeight)
                )
            }
        }
        .overlay(alignment: .top) { topButtons }
        .background(look.ground)
        .foregroundStyle(look.ink)
        .tint(look.ink)
        .sensoryFeedback(.success, trigger: pose) { _, new in new == .happy }
        .task(id: step) {
            if step == .code { await makeCode() }
        }
        .onChange(of: step) { isTitleFocused = true }
        .onChange(of: makeError) { isTitleFocused = true }
        .onAppear { Orientation.uprightPageChanged(isOpen: true) }
        .onDisappear { Orientation.uprightPageChanged(isOpen: false) }
        .modifier(sheets)
    }

    private var topButtons: some View {
        HStack {
            if steps.count > 1 {
                roundButton("Back", icon: "chevron.backward") {
                    steps.removeLast()
                }
            }
            Spacer()
            if isTest {
                roundButton("Close Test", icon: "xmark", action: onFinish)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
    }

    private func roundButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(look.ink.opacity(0.12), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(ZoomPressStyle())
        .accessibilityLabel(label)
    }

    // MARK: Text and buttons

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.bricolage(38, relativeTo: .largeTitle))
                .tracking(-1.1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            Text(lead)
                .font(.body)
                .foregroundStyle(look.soft)
            VStack(spacing: 8) { buttons }
                .padding(.top, 12)
            if step == .signIn {
                Text("You sign in on Google’s own page. Your sign-in stays on this iPhone and never syncs.")
                    .font(.footnote)
                    .foregroundStyle(look.soft)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private var title: String {
        switch step {
        case .welcome: "Welcome to WoofPlay"
        case .code: tag != .missing ? "This tag is yours" : isOffline ? "You’re offline" : "No code yet"
        case .existing: "Welcome back"
        case .signIn: steps.count > 1 ? "Now, sign in" : "Sign in"
        }
    }

    private var lead: String {
        switch step {
        case .welcome:
            "YouTube, Twitch and your own videos, all in one player."
        case .code:
            if tag != .missing {
                "Its sync code works in every Woof app, and brings your recap history and badges to your other devices. Keep it private. If you lose it, nobody can get it back for you."
            } else if isOffline {
                "We couldn’t make your code. Check your internet connection, then try again."
            } else {
                makeError?.localizedDescription ?? ""
            }
        case .existing:
            "Enter the sync code you saved. It’s also in the settings of your other Woof apps."
        case .signIn:
            "Your subscriptions and playlists come with you."
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch step {
        case .welcome:
            button("Get Started", .main, action: start)
            button("I Have a Sync Code", .plain) { go(to: .existing) }
        case .code:
            codeButtons
        case .existing:
            codeField
            button(isChecking ? "Checking…" : "Continue", .main, isBusy: isChecking, action: checkEntry)
                .disabled(isChecking)
        case .signIn:
            signInButtons
        }
    }

    @ViewBuilder
    private var codeButtons: some View {
        switch tag {
        case .code:
            // One under the other when large text doesn't fit side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { saveAndCopy }
                VStack(spacing: 8) { saveAndCopy }
            }
            if isKept {
                button("Continue", .main, action: finishCode)
            } else {
                button("Save It Later", .plain) { confirmsLater = true }
            }
        case .missing:
            button("Try Again", .main) { Task { await makeCode() } }
            button("Set Up Sync Later", .plain, action: finishCode)
        case .making, .paw:
            button("Making Your Code…", .main) {}
                .disabled(true)
        }
    }

    @ViewBuilder
    private var saveAndCopy: some View {
        button(isSaved ? "Saved" : isKept ? "Save" : "Save Code", isKept ? .soft : .main, icon: isSaved ? "checkmark" : "square.and.arrow.up") {
            isSaving = true
        }
        button(isCopied ? "Copied" : "Copy", .soft, icon: isCopied ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = code
            isCopied = true
        }
    }

    private var codeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $entry, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX").foregroundStyle(look.soft))
                .font(.body.weight(.bold).monospacedDigit())
                .multilineTextAlignment(.center)
                .syncCodeKeyboard()
                .onSubmit(checkEntry)
                .accessibilityLabel("Your sync code")
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(look.field, in: .rect(cornerRadius: 15))
            if let entryError {
                Text(entryError)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(look.bad)
            }
        }
    }

    @ViewBuilder
    private var signInButtons: some View {
        googleButton
        twitchButton
        if hasGoogle {
            button("Open WoofPlay", .main, action: onFinish)
        }
    }

    private var googleButton: some View {
        button(hasGoogle ? "Google Added" : "Continue with Google", .sticker, icon: hasGoogle ? "checkmark" : nil, logo: hasGoogle ? nil : WelcomeArt.google) {
            if isTest { hasTestGoogle = true } else { isAddingGoogle = true }
        }
        .rotationEffect(.degrees(-0.8))
        .disabled(hasGoogle)
    }

    private var twitchButton: some View {
        button(hasTwitch ? "Twitch Added" : "Add Twitch (Optional)", .sticker, icon: hasTwitch ? "checkmark" : nil, logo: hasTwitch ? nil : WelcomeArt.twitch) {
            if isTest { hasTestTwitch = true } else { isAddingTwitch = true }
        }
        .rotationEffect(.degrees(0.7))
        .disabled(hasTwitch)
    }

    private func button(
        _ title: String,
        _ kind: WelcomeButtonFace.Kind,
        icon: String? = nil,
        logo: UIImage? = nil,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            WelcomeButtonFace(title: title, kind: kind, icon: icon, logo: logo, isBusy: isBusy, look: look)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.97))
    }

    private var sheets: WelcomeSheets {
        WelcomeSheets(
            code: code,
            isSaving: $isSaving,
            isSaved: $isSaved,
            confirmsLater: $confirmsLater,
            asksForCode: $asksForCode,
            isAddingGoogle: $isAddingGoogle,
            isAddingTwitch: $isAddingTwitch,
            signInFailed: $signInFailed,
            onSaveLater: finishCode,
            onUseCode: { go(to: .existing) },
            onMakeCode: { go(to: .code) }
        )
    }

    // MARK: Actions

    /// The code step makes a code as soon as it opens if there isn't one yet, so this asks first.
    private func start() {
        if code == nil { asksForCode = true } else { go(to: .code) }
    }

    private func makeCode() async {
        guard code == nil, !isMaking else { return }
        isMaking = true
        makeError = nil
        defer { isMaking = false }
        do {
            _ = try await SyncAccount.shared.makeCode()
        } catch {
            makeError = error as? SyncError ?? .noAnswer
        }
    }

    private func checkEntry() {
        guard !isChecking else { return }
        isChecking = true
        entryError = nil
        Task {
            defer { isChecking = false }
            do {
                if isTest {
                    guard SyncAccount.normalized(entry) != nil else { throw SyncError.badCode }
                    try? await Task.sleep(for: Self.testDelay)
                } else {
                    try await SyncAccount.shared.use(entry)
                    // These were about the code before this one.
                    isSaved = false
                    isCopied = false
                }
                // Back may have been pressed while the code was being checked.
                if step == .existing { finishCode() }
            } catch {
                entryError = error.localizedDescription
                UIAccessibility.post(notification: .announcement, argument: error.localizedDescription)
            }
        }
    }

    /// From here on, WoofPlay opens at the sign-in, even if it's closed before the sign-in is done.
    private func finishCode() {
        if !isTest { UserDefaults.standard.set(true, forKey: Self.isCodeDoneKey) }
        go(to: .signIn)
    }

    /// A quick second tap doesn't add the step twice.
    private func go(to next: Step) {
        if step != next { steps.append(next) }
    }
}

/// Everything the welcome opens on top of itself. Split from its `body`, so each part type-checks on its own.
private struct WelcomeSheets: ViewModifier {
    let code: String?
    @Binding var isSaving: Bool
    @Binding var isSaved: Bool
    @Binding var confirmsLater: Bool
    @Binding var asksForCode: Bool
    @Binding var isAddingGoogle: Bool
    @Binding var isAddingTwitch: Bool
    @Binding var signInFailed: Bool
    let onSaveLater: () -> Void
    let onUseCode: () -> Void
    let onMakeCode: () -> Void
    @EnvironmentObject private var session: Session

    func body(content: Content) -> some View {
        content
            .saveCodeSheet(isPresented: $isSaving, code: code) { isSaved = true }
            .newCodeAlert(isPresented: $asksForCode, onUse: onUseCode, onMake: onMakeCode)
            .alert("Save your code later?", isPresented: $confirmsLater) {
                Button("Go Back", role: .cancel) {}
                Button("Save Later", action: onSaveLater)
            } message: {
                Text("It stays in Settings. If you lose this iPhone before you save it, your synced data can’t be recovered.")
            }
            .sheet(isPresented: $isAddingGoogle) {
                GoogleSignInSheet(title: "Sign In") { auth in
                    if let auth {
                        Task { await session.signIn(auth) }
                    } else {
                        signInFailed = true
                    }
                }
            }
            .sheet(isPresented: $isAddingTwitch) { TwitchSignInView() }
            .alert("Sign-in didn't finish", isPresented: $signInFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try signing in again.")
            }
    }
}

// MARK: - Look

/// The website's sticker colours.
struct WelcomeLook {
    let ground, ink, soft, main, onMain, field, bad: Color

    static let light = WelcomeLook(
        ground: Color(hex: 0x52d3a2), ink: Color(hex: 0x04261a), soft: Color(hex: 0x0b4130),
        main: Color(hex: 0x04261a), onMain: .white, field: Color(hex: 0xfdfdfb), bad: Color(hex: 0x7a1020)
    )
    static let dark = WelcomeLook(
        ground: Color(hex: 0x0b3a2a), ink: Color(hex: 0xf3fff9), soft: Color(hex: 0xb9e3d1),
        main: Color(hex: 0xffe23a), onMain: Color(hex: 0x1a1b20), field: Color(hex: 0x14523d), bad: Color(hex: 0xffb3bd)
    )
}

/// Stickers from the website, next to this file in the Welcome folder. They're loaded the first time they're shown.
private enum WelcomeArt {
    static let icon = load("app-woofplay")
    static let video = load("video-cabin")
    static let play = load("tile-play")
    static let bone = load("bone")
    static let google = load("logo-google")
    static let twitch = load("logo-twitch")

    private static func load(_ name: String) -> UIImage {
        guard let path = Bundle.main.path(forResource: name, ofType: "webp"), let image = UIImage(contentsOfFile: path) else {
            assertionFailure("\(name).webp isn't in the app")
            return UIImage()
        }
        return image
    }
}

private struct WelcomeButtonFace: View {
    enum Kind {
        case main, soft, plain, sticker
    }

    let title: String
    let kind: Kind
    let icon: String?
    let logo: UIImage?
    let isBusy: Bool
    let look: WelcomeLook

    var body: some View {
        HStack(spacing: 9) {
            if isBusy {
                ProgressView().tint(ink)
            } else if let icon {
                Image(systemName: icon)
            } else if let logo {
                Image(uiImage: logo).resizable().frame(width: 20, height: 20)
            }
            Text(title)
        }
        .font(.body.weight(.semibold))
        .multilineTextAlignment(.center)
        .foregroundStyle(ink)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(fill, in: .rect(cornerRadius: kind == .sticker ? 17 : 25))
        .contentShape(.rect)
        .shadow(color: .black.opacity(kind == .sticker ? 0.2 : 0), radius: 3, y: 3)
    }

    private var ink: Color {
        switch kind {
        case .main: look.onMain
        case .soft, .plain: look.ink
        case .sticker: Color(hex: 0x1a1b20)
        }
    }

    private var fill: Color {
        switch kind {
        case .main: look.main
        case .soft: look.ink.opacity(0.11)
        case .plain: .clear
        case .sticker: Color(hex: 0xfdfdfb)
        }
    }

    private var height: CGFloat {
        switch kind {
        case .main, .soft: 50
        case .plain: 44
        case .sticker: 56
        }
    }
}

// MARK: - Scene

/// The sticker table. It's laid out on a screen 390 points wide, then sized to the space above the text.
private struct WelcomeScene: View {
    let step: WelcomeView.Step
    let pose: PupPose
    let tag: PupTag.Content
    let isStamped: Bool
    /// The part of the screen above the text.
    let room: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0
    @State private var swings = 0

    private static let width: CGFloat = 390
    /// The layout counts from the top of the screen, and the safe area starts here.
    private static let top: CGFloat = 54
    /// How far down the stickers reach below `top`, close to the tag and with the pup whole.
    private static let reach: CGFloat = 462
    /// The same while there's more text, when the scene is smaller and higher.
    private static let smallReach: CGFloat = 350
    private static let smallScale: CGFloat = 0.8
    private static let smallLift: CGFloat = 22
    /// Smaller than this, the stickers are only clutter: large text or the keyboard needs the space.
    private static let minimumFit: CGFloat = 0.35
    private static let glide = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 1)
    /// Where the tag hangs from the collar, in the pup's box. The body turns just below it.
    private static let collar = CGPoint(x: 425, y: 215)
    private static let bodyJoint = UnitPoint(x: 425 / 570, y: 217 / 400)

    /// The view is close to the tag, to read its code.
    private var isClose: Bool { step == .code }
    private var isSmall: Bool { step == .existing || step == .signIn }
    private var fit: CGFloat { min(room.width / Self.width, room.height / (isSmall ? Self.smallReach : Self.reach)) }

    private var scale: CGFloat { max(fit, 0.01) * (isSmall ? Self.smallScale : 1) }

    /// Where a sticker sits: its top left corner before it's turned and resized around its middle.
    private struct Spot {
        let x, y: CGFloat
        let degrees: Double
        var scale: CGFloat = 1
        var opacity = 1.0
    }

    private var videoSpot: Spot {
        if isClose { return Spot(x: -220, y: 42, degrees: -18, opacity: 0) }
        return isSmall ? Spot(x: 36, y: 94, degrees: -9) : Spot(x: -30, y: 76, degrees: -9)
    }

    private var playSpot: Spot {
        isClose ? Spot(x: -142, y: 256, degrees: -30, opacity: 0) : Spot(x: 18, y: 196, degrees: -8)
    }

    private var boneSpot: Spot {
        isClose ? Spot(x: 314, y: 380, degrees: 28) : Spot(x: 288, y: 440, degrees: -6)
    }

    private var iconSpot: Spot {
        isClose ? Spot(x: -14, y: 104, degrees: -10, scale: 0.42) : Spot(x: 152, y: 112, degrees: 5)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            sticker(WelcomeArt.video, width: 230, at: videoSpot)
            sticker(WelcomeArt.play, width: 132, at: playSpot)
            sticker(WelcomeArt.bone, width: 92, at: boneSpot)
            sticker(WelcomeArt.icon, width: 204, at: iconSpot)
            pup
        }
        .frame(width: Self.width, height: Self.top + Self.reach, alignment: .topLeading)
        .offset(y: isSmall ? -Self.top - Self.smallLift : -Self.top)
        .scaleEffect(scale, anchor: .top)
        .opacity(fit < Self.minimumFit ? 0 : 1)
        .animation(reduceMotion ? nil : Self.glide, value: step)
        .animation(reduceMotion ? nil : Self.glide, value: fit)
        .allowsHitTesting(false)
        .onAppear(perform: swing)
        .onChange(of: step) { if step == .welcome || step == .code { swing() } }
        .onChange(of: pose) { if pose == .happy, !reduceMotion { hops += 1 } }
    }

    private func swing() {
        if !reduceMotion { swings += 1 }
    }

    private func sticker(_ image: UIImage, width: CGFloat, at spot: Spot) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: width)
            .rotationEffect(.degrees(spot.degrees))
            .scaleEffect(spot.scale)
            .shadow(color: .black.opacity(0.2), radius: 5, y: 5)
            .offset(x: spot.x, y: spot.y)
            .opacity(spot.opacity)
            .accessibilityHidden(true)
    }

    /// Close up, the pup leans back to show its tag and keeps its head level.
    private var pup: some View {
        // Lower close up, so the ears stay clear of the Dynamic Island.
        let hop: Double = isClose ? 20 : 60
        return ZStack(alignment: .topLeading) {
            PupView(pose: pose, headTurn: isClose && pose != .sad ? 15 : 0)
                .rotationEffect(.degrees(isClose ? -24 : 0), anchor: Self.bodyJoint)
            hangingTag
        }
        .frame(width: PupView.size.width, height: PupView.size.height, alignment: .topLeading)
        .keyframeAnimator(initialValue: 0.0, trigger: hops) { view, height in
            view.offset(y: -height)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(hop, duration: 0.18, timingCurve: .easeOut)
                LinearKeyframe(0.0, duration: 0.27, timingCurve: .easeIn)
            }
        }
        .scaleEffect(isClose ? 0.92 : 0.6, anchor: .topLeading)
        .offset(x: isClose ? -196 : 8, y: isClose ? 52 : 268)
    }

    private var hangingTag: some View {
        let hook = PupTag.hookAnchor
        // Each swing goes less far than the one before. Close up, it starts with a bigger one.
        let angles: [Double] = isClose ? [-15, 10, -5, 2] : [9, -5, 2, 0]
        return PupTag(content: tag, isSaved: isStamped)
            .rotationEffect(.degrees(isStamped ? -3 : 0), anchor: hook)
            .animation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.45), value: isStamped)
            .keyframeAnimator(initialValue: 0.0, trigger: swings) { view, degrees in
                view.rotationEffect(.degrees(degrees), anchor: hook)
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(angles[0])
                    CubicKeyframe(angles[1], duration: 0.5)
                    CubicKeyframe(angles[2], duration: 0.4)
                    CubicKeyframe(angles[3], duration: 0.4)
                    CubicKeyframe(0.0, duration: 0.4)
                }
            }
            .scaleEffect(isClose ? 1.06 : 0.32, anchor: hook)
            .offset(x: Self.collar.x - PupTag.hook.x, y: Self.collar.y - PupTag.hook.y)
    }
}
