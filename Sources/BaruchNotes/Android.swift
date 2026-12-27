#if os(Android)
import Foundation

// What Foundation has on the Mac and lacks on Android.
extension String {
    /// Baruch's own messages are only in English there.
    init(localized text: String) { self = text }
}
#endif
