import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import SwiftyTube

extension Int {
    /// "1.2K", like YouTube's like count.
    var compactText: String {
        formatted(.number.notation(.compactName))
    }
}

extension Double {
    var clockText: String {
        // Duration.seconds crashes on an invalid number.
        guard isFinite else { return "0:00" }
        let pattern: Duration.TimeFormatStyle.Pattern = self >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(self).formatted(.time(pattern: pattern))
    }

    /// "1.5x", as on the speed chip.
    var speedText: String {
        formatted(.number.precision(.fractionLength(0...2))) + "x"
    }
}
