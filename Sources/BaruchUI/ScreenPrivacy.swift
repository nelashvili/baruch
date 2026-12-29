import AppKit
import SwiftUI

/// Keeps the app's own windows out of screen sharing, recordings and screenshots, so what is suggested or looked up during a
/// call isn't seen by the people on it. The user can turn it off.
///
/// It covers every window of the process, so only one whose windows are all Baruch's starts it. Otherwise no window is touched.
@MainActor @Observable public final class ScreenPrivacy {
    public static let shared = ScreenPrivacy()
    var isStarted: Bool { watch != nil }

    private static let key = "showsInScreenSharing"
    /// Off unless the user turned it on.
    public var isShown: Bool {
        get { access(keyPath: \.isShown); return WindowPlace.defaults.bool(forKey: Self.key) }
        set { withMutation(keyPath: \.isShown) { WindowPlace.defaults.set(newValue, forKey: Self.key) }; apply() }
    }

    private static let explainedKey = "explainedScreenPrivacy"
    /// Whoever finds a window missing from a screenshot may take it for a bug. One who used the switch already knows.
    var needsExplaining: Bool {
        access(keyPath: \.needsExplaining)
        return isStarted && !isShown && WindowPlace.defaults.object(forKey: Self.key) == nil && !WindowPlace.defaults.bool(forKey: Self.explainedKey)
    }
    func explained() {
        guard needsExplaining else { return }
        withMutation(keyPath: \.needsExplaining) { WindowPlace.defaults.set(true, forKey: Self.explainedKey) }
    }

    /// For an app that shows `SettingsView`: then the "…" menus open that instead. It has to be the app's `Settings` scene.
    public var isInSettings = false

    private var watch: (any NSObjectProtocol)?

    /// From now on, for every window of this app: also dialogs, menus and tips, which can hold words from the call.
    public func start() {
        guard watch == nil else { return }
        watch = NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { ScreenPrivacy.shared.apply() }
        }
        apply()
    }

    private func apply() {
        guard watch != nil, let app = NSApp else { return }
        let wanted: NSWindow.SharingType = isShown ? .readOnly : .none
        for window in app.windows where window.sharingType != wanted { window.sharingType = wanted }
    }

    func stop() {
        watch.map(NotificationCenter.default.removeObserver)
        watch = nil
    }
}

/// The choice in the window's own menu, or the way to it in an app with settings.
struct ScreenPrivacyToggle: View {
    @Bindable private var privacy = ScreenPrivacy.shared

    var body: some View {
        if privacy.isInSettings {
            Divider()
            SettingsLink { Text("Settings…") }
        } else if privacy.isStarted {
            Divider()
            Toggle("Show in Screen Sharing and Screenshots", isOn: $privacy.isShown)
        }
    }
}
