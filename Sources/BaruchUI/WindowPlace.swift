import AppKit
import SwiftUI

/// Makes the main window a narrow strip at one edge of the screen, next to the meeting, and back.
/// It stays an ordinary window: others can cover it, and it can be moved, resized and minimized.
@MainActor public enum WindowPlace {
    public enum Edge: String, Sendable { case left, right }

    /// Narrower than this, the list of calls folds into a menu.
    nonisolated static let narrow: CGFloat = 640
    private static let stripWidth: CGFloat = 360
    private static var fullFrame: NSRect?

    /// Where the choice about screen sharing is remembered. Tests give their own.
    static var defaults = UserDefaults.standard
    /// The part of each screen that windows can use. Tests give their own.
    static var screens: () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) }

    /// Whether enough of it shows to see it and drag it by its top.
    private static func isOnScreen(_ frame: NSRect) -> Bool {
        let top = NSRect(x: frame.minX, y: frame.maxY - 40, width: frame.width, height: 40)
        return screens().contains { $0.intersection(top).width >= min(200, frame.width / 2) }
    }

    /// The screen it is on, or the first when that one is gone.
    private static func screen(of window: NSWindow) -> NSRect {
        let all = screens()
        return all.first { $0.intersects(window.frame) } ?? all.first ?? window.frame
    }

    /// The usual size, in the middle.
    private static func usual(for window: NSWindow) -> NSRect {
        let screen = screen(of: window), size = NSSize(width: min(1120, screen.width), height: min(760, screen.height))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    private static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }

    public static func send(to edge: Edge) {
        guard let window else { return }
        guard !window.styleMask.contains(.fullScreen) else { return leaveFullScreen(window) { send(to: edge) } }
        if window.frame.width >= narrow { fullFrame = window.frame }
        move(window, to: strip(edge, on: window))
    }

    private static func strip(_ edge: Edge, on window: NSWindow) -> NSRect {
        let screen = screen(of: window)
        return NSRect(x: edge == .left ? screen.minX : screen.maxX - stripWidth, y: screen.minY, width: stripWidth, height: screen.height)
    }

    /// Back to the size it had before, or the usual one.
    public static func restore() {
        guard let window else { return }
        move(window, to: fullFrame.flatMap { isOnScreen($0) ? $0 : nil } ?? usual(for: window))
    }

    private static func move(_ window: NSWindow, to frame: NSRect) {
        window.setFrame(frame, display: true, animate: window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        window.makeKeyAndOrderFront(nil)
    }

    private static func leaveFullScreen(_ window: NSWindow, then action: @escaping @MainActor () -> Void) {
        Task {
            let left = NotificationCenter.default.notifications(named: NSWindow.didExitFullScreenNotification, object: window).map { _ in }
            window.toggleFullScreen(nil)
            for await _ in left { break }
            action()
        }
    }
}

/// The same choices in the Window menu.
public struct WindowPlaceCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Send to Left Side") { WindowPlace.send(to: .left) }.keyboardShortcut(.leftArrow, modifiers: [.control, .command])
            Button("Send to Right Side") { WindowPlace.send(to: .right) }.keyboardShortcut(.rightArrow, modifiers: [.control, .command])
            Button("Back to Full Size") { WindowPlace.restore() }.keyboardShortcut(.upArrow, modifiers: [.control, .command])
        }
    }
}
