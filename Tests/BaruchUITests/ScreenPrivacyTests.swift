import AppKit
import Testing
@testable import BaruchUI

extension WindowPlaceTests {
    @Test func windowsStayOutOfScreenSharingOnlyWhereItIsStarted() {
        func window() -> NSWindow {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        }
        func update() { NotificationCenter.default.post(name: NSApplication.didUpdateNotification, object: NSApp) }
        let first = window(), privacy = ScreenPrivacy.shared, usual = first.sharingType
        update()
        #expect(first.sharingType == usual && usual != .none)  // A host's window: not touched.

        privacy.start()
        defer { privacy.stop() }
        #expect(!privacy.isShown && first.sharingType == .none)
        let dialog = window()
        update()
        #expect(dialog.sharingType == .none)
        privacy.isShown = true
        #expect(first.sharingType == .readOnly && dialog.sharingType == .readOnly)
        #expect(WindowPlace.defaults.bool(forKey: "showsInScreenSharing"))
        privacy.isShown = false
        #expect(first.sharingType == .none)
    }

    @Test func hidingIsExplainedOnceAndOnlyWhereItHappens() {
        let privacy = ScreenPrivacy.shared, keys = ["showsInScreenSharing", "explainedScreenPrivacy"]
        func forget() { keys.forEach(WindowPlace.defaults.removeObject) }
        forget()
        defer { privacy.stop(); forget() }
        #expect(!privacy.needsExplaining)  // Nothing is hidden.
        privacy.start()
        #expect(privacy.needsExplaining)
        privacy.isShown = true
        #expect(!privacy.needsExplaining)
        privacy.isShown = false
        #expect(!privacy.needsExplaining)  // Whoever used the switch knows.
        forget()
        privacy.explained()
        #expect(!privacy.needsExplaining)
    }
}
