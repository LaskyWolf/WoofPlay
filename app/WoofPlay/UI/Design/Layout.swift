import CoreMotion
import SwiftUI

/// Values from Woof Music's DesignTokens and FilterChipBar.
enum Layout {
    static let screenPadding: CGFloat = 16
    static let rowSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 12
    static let cardSpacing: CGFloat = 4
    static let chipSpacing: CGFloat = 8
    static let rowPadding: CGFloat = 6
    static let tileRadius: CGFloat = 12
    /// A channel's picture: large on its own page, medium in the Library, small everywhere else.
    static let avatarSmall: CGFloat = 36
    static let avatarMedium: CGFloat = 60
    static let avatarLarge: CGFloat = 104
    /// Woof Music's medium art, for the channel card on top of search results.
    static let artMedium: CGFloat = 115
    static let cardRadius: CGFloat = 8
    static let sheetRadius: CGFloat = 16
    static let homeCardRadius: CGFloat = 18
    static let menuRowSpacing: CGFloat = 14
    static let sectionGap: CGFloat = 16
    static let artSmall: CGFloat = 60
    static let artLarge: CGFloat = 160
    /// Between a tab's filters and the first card under them, the same in every tab.
    static let contentTopGap = chipSpacing
    /// A tab's left column in landscape, with `screenPadding` on both sides, the same in every tab.
    static let sideColumnWidth: CGFloat = 300
    /// Goes above a tab's small rows in landscape, so the first cover lines up with the card beside it.
    static let sideFeedTopGap = contentTopGap - rowPadding
    /// How far the fade behind a tab's header reaches below it.
    static let headerFadeOverhang: CGFloat = 24
    /// Height of the row under each tab title.
    static let controlHeight: CGFloat = 40
    /// The only cover widths. Video: small in lists, medium in sideways strips, big (the full width) in feeds.
    static let videoSmall: CGFloat = 112
    static let videoMedium: CGFloat = 150
    /// Short: medium in shelves, big in a two-column grid.
    static let shortMedium: CGFloat = 150
    static let videoAspect: CGFloat = 16 / 9
    static let shortAspect: CGFloat = 9 / 16
    /// Room above a cover for its tilted stickers and their shadows.
    static let markRoom: CGFloat = 12
    static let rowInsets = EdgeInsets(top: rowPadding * 2, leading: screenPadding, bottom: rowPadding * 2, trailing: screenPadding)
}

/// The app turns with the phone. Full screen holds landscape until it's closed.
enum Orientation {
    private(set) static var mask = UIInterfaceOrientationMask.allButUpsideDown

    private static let motion = CMMotionManager()
    private static let tiltCheck: TimeInterval = 0.5
    /// Share of gravity along one edge that counts as the phone being turned that way.
    private static let tiltThreshold = 0.7
    /// Pressing the button only needs to know which way the phone leans, so a little is enough.
    private static let leanThreshold = 0.1

    static func videoPageChanged(isOpen: Bool) {
        if !isOpen { motion.stopAccelerometerUpdates() }
        apply(.allButUpsideDown, request: nil)
    }

    /// While one is open, `apply` ignores what the video page and the sensor ask for.
    private static var isUprightPageOpen = false

    /// Shorts are upright videos and the welcome is laid out upright, so these pages never turn,
    /// and turn back a phone already on its side.
    static func uprightPageChanged(isOpen: Bool) {
        isUprightPageOpen = isOpen
        apply(.allButUpsideDown, request: nil)
    }

    /// Full screen stays until it's closed, however the phone is held. Closing it always turns the screen upright,
    /// and holds it there so a phone still on its side doesn't open full screen again.
    static func setFullscreen(_ isFullscreen: Bool) {
        if isFullscreen {
            followTilt()
        } else {
            motion.stopAccelerometerUpdates()
            apply(.portrait, request: .portrait)
            unlockIfHeldUpright()
        }
    }

    /// Rotation lock stops iOS from turning the screen, so full screen reads the tilt itself:
    /// first to pick the side, then every half second to follow the phone from one side to the other.
    private static func followTilt() {
        guard motion.isAccelerometerAvailable else {
            apply(.landscape, request: .landscapeRight)
            return
        }
        var side: UIInterfaceOrientationMask?
        motion.accelerometerUpdateInterval = tiltCheck
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let gravity = data?.acceleration else { return }
            let turned = side == nil ? Self.firstSide(x: gravity.x) : Self.side(x: gravity.x)
            guard let newSide = turned, newSide != side else { return }
            side = newSide
            apply(.landscape, request: newSide)
        }
    }

    /// Gravity along the phone's width: +1 when its right edge points down. Upright or flat is neither side.
    static func side(x: Double) -> UIInterfaceOrientationMask? {
        // The right edge down puts the top of the screen on the left, which the interface calls landscapeLeft.
        if x > tiltThreshold { return .landscapeLeft }
        if x < -tiltThreshold { return .landscapeRight }
        return nil
    }

    /// The side the phone already leans to. Straight up or flat on a table says nothing, so it takes the usual one.
    static func firstSide(x: Double) -> UIInterfaceOrientationMask {
        x > leanThreshold ? .landscapeLeft : .landscapeRight
    }

    static func selfCheck() {
        assert(firstSide(x: 0.95) == .landscapeLeft)
        assert(firstSide(x: 0.3) == .landscapeLeft)
        assert(firstSide(x: -0.3) == .landscapeRight)
        assert(firstSide(x: 0.02) == .landscapeRight)
        assert(side(x: 0.95) == .landscapeLeft)
        assert(side(x: -0.95) == .landscapeRight)
        // Held upright keeps the side it's on.
        assert(side(x: 0) == nil)
    }

    /// After leaving full screen, rotation comes back once the phone is held upright.
    static func unlockIfHeldUpright() {
        if mask == .portrait, UIDevice.current.orientation.isPortrait {
            apply(.allButUpsideDown, request: nil)
        }
    }

    private static func apply(_ newMask: UIInterfaceOrientationMask, request: UIInterfaceOrientationMask?) {
        let request: UIInterfaceOrientationMask? = isUprightPageOpen ? .portrait : request
        mask = isUprightPageOpen ? .portrait : newMask
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var controller = scene?.keyWindow?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        if let request {
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: request))
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        _ = DownloadStore.shared
        CrashReports.shared.start()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        DownloadStore.shared.backgroundCompletion = completionHandler
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientation.mask
    }
}
