import AppKit
import Testing
@testable import BaruchUI

@MainActor @Suite(.serialized)
struct WindowPlaceTests {
    private let window: NSWindow, full = NSRect(x: 80, y: 80, width: 900, height: 600)

    init() {
        _ = NSApplication.shared
        for old in NSApp.windows { old.identifier = nil }
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.setFrame(full, display: false)
        WindowPlace.defaults = UserDefaults(suiteName: "WindowPlaceTests")!
        WindowPlace.defaults.removePersistentDomain(forName: "WindowPlaceTests")
        WindowPlace.screens = { NSScreen.screens.map(\.visibleFrame) }
    }

    @Test func aStripAtOneSideAndBack() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 870)
        WindowPlace.screens = { [screen] }
        WindowPlace.send(to: .right)
        #expect(window.frame == NSRect(x: 1080, y: 0, width: 360, height: 870))
        WindowPlace.send(to: .left)
        #expect(window.frame == NSRect(x: 0, y: 0, width: 360, height: 870))
        WindowPlace.restore()
        #expect(window.frame == full && window.level == .normal)
        window.orderOut(nil)
    }

    @Test func aScreenThatIsGoneIsNotGoneBackTo() {
        let desk = NSRect(x: 0, y: 0, width: 1440, height: 870), second = NSRect(x: 1440, y: 0, width: 1920, height: 1050)
        WindowPlace.screens = { [desk, second] }
        window.setFrame(NSRect(x: 1700, y: 100, width: 900, height: 600), display: false)
        WindowPlace.send(to: .right)
        WindowPlace.screens = { [desk] }
        WindowPlace.restore()
        #expect(desk.contains(window.frame) && window.frame.width == 1120)
        window.orderOut(nil)
    }
}
