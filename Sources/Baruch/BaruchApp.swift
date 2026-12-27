import BaruchKit
import BaruchUI
import SwiftUI

@main
struct BaruchApp: App {
    @NSApplicationDelegateAdaptor(CleanExit.self) private var cleanExit
    @State private var model: AppModel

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
    }

    var body: some Scene {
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
        .commands {
            WindowPlaceCommands()
        }
        Settings { SettingsView(setup: $model.setup, callUsesClaude: model.callUsesClaude).onAppear { ScreenPrivacy.shared.start() } }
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
            settings: { dismiss(); openSettings(); NSApp.activate() }))
            .onAppear { ScreenPrivacy.shared.start() }
            .task { if !AutomatedRun.isRequested { await model.watchApps() } }
    }

    private func show(_ selection: UUID?) {
        dismiss()
        model.selection = selection
        openWindow(id: "main")
        NSApp.activate()
    }
}
