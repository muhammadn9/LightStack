import SwiftUI

/// Shared animation curves. Physics-based springs rather than fixed-duration
/// easing, so interrupted gestures retarget smoothly instead of snapping.
enum AppMotion {

    /// Card expand / collapse. Settles quickly with a trace of overshoot.
    static let cardExpand = Animation.spring(response: 0.38, dampingFraction: 0.78)
}
