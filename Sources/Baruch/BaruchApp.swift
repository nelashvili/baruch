import BaruchCore
import BaruchKit
import BaruchUI
import SwiftUI

@main
struct BaruchApp: App {
    @NSApplicationDelegateAdaptor(CleanExit.self) private var cleanExit
    @State private var model: AppModel
    @State private var updater = Updater.shared
    @State private var usage = UsageLog.shared
    @State private var agents = AgentConnections()
    @State private var meetings: MeetingNotice
    @Environment(\.openWindow) private var openWindow

    init() {
        EarlierSettings.take()  // Before anything reads a setting.
        // build.sh puts it in the app. Without it, as with `swift run`, Homebrew's is used.
        if let server = Bundle.main.url(forAuxiliaryExecutable: "whisper-server") {
            Engines.configure(modelFolder: .applicationSupportDirectory.appending(path: "Baruch"), whisperServer: server, llamaServer: Bundle.main.url(forAuxiliaryExecutable: "llama-server"))
        }
        UsageLog.shared.begin()
        // Test calls never end up among the user's own.
        let model = AppModel(store: AutomatedRun.isRequested ? nil : FolderStore())
        model.isUnattended = AutomatedRun.isRequested
        model.hasIntro = !AutomatedRun.isRequested
        model.usageQuestion = UsageQuestion(details: UsageLog.details, isOpen: { UsageLog.shared.isUnanswered }, answer: { UsageLog.shared.isOn = $0 })
        _model = State(initialValue: model)
        let meetings = MeetingNotice(model)
        _meetings = State(initialValue: meetings)
        let session = model.session
        session.readsAnyTab = AutomatedRun.readsAnyTab
        CleanExit.willQuit = { model.willQuit() }
        CleanExit.saveAll = { model.saveAll() }
        CleanExit.timeLeft = { session.secondsBehind }
        // Not tied to the window: macOS may not open one when the app starts in the background.
        Task { await AutomatedRun.runIfRequested(session) }
        if !AutomatedRun.isRequested { model.goOnWithHebrew() }
        Task { await Updater.shared.run(model) }
        Task { await UsageLog.shared.run(model) }
        Task { await meetings.run() }
    }

    var body: some Scene {
        let _ = CleanExit.openMain = { [openWindow] in openWindow(id: "main") }
        Window("Baruch", id: "main") {
            MainWindow(model: model).environment(\.agentsReadPrivateCalls, agents.readsPrivateCalls).frame(minWidth: 340, minHeight: 480)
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
            CommandGroup(replacing: .help) { IntroCommand(model: model) }
            CommandGroup(after: .appSettings) {
                if Uninstall.isOffered { Button("Remove \(productName)…") { Uninstall.ask(privateModel: model.privateSetup.sizeOnDisk) }.disabled(model.isBusy) }
            }
        }
        Settings {
            SettingsPage {
                SettingsView(setup: $model.setup, callUsesClaude: model.callUsesClaude, models: model.models)
                if meetings.isActive {
                    MeetingSettingsView(isOn: $meetings.isOn, permission: meetings.permission) { meetings.allow() }
                        .task { await meetings.look() }
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await meetings.look() } }
                }
                if model.showsPrivateSettings { PrivateSettingsView(model.privateSetup, actions: model.privateActions) }
                CalendarSettingsView(isOn: Binding { model.usesCalendar } set: { isOn in Task { await model.useCalendar(isOn) } }, isDenied: model.isCalendarDenied)
                if let settings = agents.settingsForOthers {
                    AgentsSettingsView(agents: agents.agents, readsPrivateCalls: $agents.readsPrivateCalls, settingsForOthers: settings,
                                       details: URL(string: "https://github.com/nelashvili/baruch/blob/main/docs/details.md#your-calls-in-other-ai-agents")!,
                                       connect: { agent in Task { await agents.connect(agent) } }, disconnect: { agent in Task { await agents.disconnect(agent) } })
                }
                if let version = updater.current {
                    UpdateSettingsView(version: version.description, state: updater.state, isAutomatic: $updater.isAutomatic,
                                       canCheck: model.session.state == .idle, canRestart: !model.isBusy,
                                       check: { Task { await updater.check(byUser: true) } }, restart: { updater.restart(model) })
                }
                if usage.isActive {
                    UsageSettingsView(isOn: $usage.isOn, details: UsageLog.details)
                }
                DataSettingsView(hasVoice: model.hasVoice, canUninstall: !model.isBusy, forgetVoice: { model.forgetVoice() },
                                 uninstall: Uninstall.isOffered ? { Uninstall.ask(privateModel: model.privateSetup.sizeOnDisk) } : nil)
            }
            .onChange(of: ScreenPrivacy.shared.isShown) { _, isShown in
                Usage.tell(.settingChanged, [.setting: .name(UsageSetting.hidesFromSharing), .isOn: .flag(!isShown), .duringCall: .flag(model.ongoing != nil)])
            }
            .onAppear { ScreenPrivacy.shared.start(); model.lookForVoice(); model.lookAtCalendar(); Task { await model.listModels() }; Task { await agents.look() } }
        }
        MenuBarExtra {
            MenuBarContent(model: model).environment(\.agentsReadPrivateCalls, agents.readsPrivateCalls)
        } label: {
            MenuBarIcon(status: model.ongoing?.status)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct IntroCommand: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("What \(productName) Does") {
            openWindow(id: "main")
            model.showIntro()
        }
        .disabled(!model.canShowIntro)
    }
}

/// Its own view, so what changes here doesn't make the whole app's scenes again.
private struct MainWindow: View {
    let model: AppModel

    var body: some View {
        MainView(model: model)
            .environment(\.updateOnStart, update)
            .environment(\.explainsScreenPrivacy, !AutomatedRun.isRequested && model.session.state == .idle)
            .environment(\.calendarOffer, model.offersCalendar ? CalendarOffer { isWanted in Task { await model.answerCalendarOffer(isWanted) } } : nil)
    }

    /// Also not while another app is on a call: someone about to press Start must find Baruch there.
    private var update: UpdateOnStart? {
        guard case .ready(let version) = Updater.shared.state, !model.isBusy, model.appOnCall == nil else { return nil }
        return UpdateOnStart(version: version) { Updater.shared.restart(model) }
    }
}

private struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MenuBarView(call: model.liveCall, detectedApp: model.appOnCall, recent: model.pastCalls(matching: ""), isPrivate: model.setup.provider == .private, actions: .init(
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
        return { Updater.shared.restart(model) }
    }

    private func show(_ selection: UUID?) {
        dismiss()
        model.selection = selection
        openWindow(id: "main")
        NSApp.activate()
    }
}
