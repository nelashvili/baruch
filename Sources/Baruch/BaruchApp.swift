import BaruchKit
import BaruchUI
import SwiftUI

@main
struct BaruchApp: App {
    @NSApplicationDelegateAdaptor(CleanExit.self) private var cleanExit
    @State private var model: AppModel
    @State private var updater = Updater.shared
    @Environment(\.openWindow) private var openWindow

    init() {
        EarlierSettings.take()  // Before anything reads a setting.
        // Test calls never end up among the user's own.
        let model = AppModel(store: AutomatedRun.isRequested ? nil : FolderStore())
        model.isUnattended = AutomatedRun.isRequested
        _model = State(initialValue: model)
        ScreenPrivacy.shared.isInSettings = true
        let session = model.session
        session.readsAnyTab = AutomatedRun.readsAnyTab
        CleanExit.willQuit = { session.save() }
        CleanExit.timeLeft = { session.secondsBehind }
        // Not tied to the window: macOS may not open one when the app starts in the background.
        Task { await AutomatedRun.runIfRequested(session) }
        Task { await Updater.shared.run(model) }
    }

    var body: some Scene {
        let _ = CleanExit.openMain = { [openWindow] in openWindow(id: "main") }
        Window("Baruch", id: "main") {
            MainView(model: model).frame(minWidth: 340, minHeight: 480)
                .onAppear { ScreenPrivacy.shared.start() }
                .onChange(of: model.session.callID, initial: true) { _, id in
                    guard AutomatedRun.isRequested, let id else { return }
                    model.selection = id
                    if let edge = AutomatedRun.side { WindowPlace.send(to: edge) }
                }
        }
        .defaultSize(width: 1120, height: 760)
        .defaultLaunchBehavior(Updater.staysInMenuBar ? .suppressed : .automatic)
        .restorationBehavior(Updater.staysInMenuBar ? .disabled : .automatic)
        .commands {
            WindowPlaceCommands()
        }
        Settings {
            VStack(spacing: 0) {
                SettingsView(setup: $model.setup, callUsesClaude: model.callUsesClaude)
                if let version = updater.current {
                    UpdateSettingsView(version: version.description, state: updater.state, isAutomatic: $updater.isAutomatic, canRestart: !model.isBusy,
                                       check: { Task { await updater.check() } }, restart: { updater.restart() })
                }
            }
            .onAppear { ScreenPrivacy.shared.start() }
        }
        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            MenuBarIcon(status: model.ongoing?.status)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MenuBarView(call: model.liveCall, detectedApp: model.appOnCall, recent: model.pastCalls(matching: ""), actions: .init(
            start: {
                let isOnCall = model.appOnCall != nil
                show(nil)
                if isOnCall { Task { await model.pressStart() } }
            }, stop: { Task { await model.stop() } },
            openMain: { show(model.ongoing?.id ?? model.selection) }, quit: { NSApp.terminate(nil) }, open: { show($0) },
            settings: { dismiss(); openSettings(); NSApp.activate() }, update: update))
            .onAppear { ScreenPrivacy.shared.start() }
            .task { if !AutomatedRun.isRequested { await model.watchApps() } }
    }

    /// Nil unless an update is ready and nothing would be lost.
    private var update: (@MainActor () -> Void)? {
        guard case .ready = Updater.shared.state, !model.isBusy else { return nil }
        return { Updater.shared.restart() }
    }

    private func show(_ selection: UUID?) {
        dismiss()
        model.selection = selection
        openWindow(id: "main")
        NSApp.activate()
    }
}
