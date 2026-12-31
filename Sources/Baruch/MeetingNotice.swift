import AppKit
import BaruchKit
import BaruchUI
import Observation
import UserNotifications

/// The notification that offers notes when a call begins, and the user's choice about it.
@MainActor @Observable
final class MeetingNotice: NSObject, UNUserNotificationCenterDelegate {
    private static let key = "asksWhenCallBegins"
    nonisolated private static let note = "call-begins", take = "take-notes", app = "app"

    var isOn = UserDefaults.standard.object(forKey: key) as? Bool ?? true {
        didSet {
            guard isOn != oldValue else { return }
            UserDefaults.standard.set(isOn, forKey: Self.key)
            Usage.tell(.settingChanged, [.setting: .name(UsageSetting.asksWhenCallBegins), .isOn: .flag(isOn), .duringCall: .flag(model.ongoing != nil)])
            if isOn, permission == .notAsked { Task { await ask() } }
        }
    }
    private(set) var permission = MeetingSettingsView.Permission.notAsked
    /// macOS has notifications only for an app, not for what `swift run` starts.
    let isActive = !AutomatedRun.isRequested && Bundle.main.bundleURL.pathExtension == "app"
    @ObservationIgnored private let model: AppModel

    init(_ model: AppModel) {
        self.model = model
        super.init()
        guard isActive else { return }
        // Before the app has launched, or the click that started it is lost.
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.note, actions: [
            UNNotificationAction(identifier: Self.take, title: String(localized: "Take notes"), options: .foreground),
        ], intentIdentifiers: [])])
    }

    /// Goes on for as long as Baruch runs.
    func run() async {
        guard isActive else { return }
        withdraw()  // Left from before Baruch last quit.
        await look()
        async let calls: Void = askAfterCall()
        await MeetingWatch(model).run(isAllowed: { self.isOn && self.permission == .allowed }, offer: show, withdraw: withdraw)
        await calls
    }

    // MARK: The permission

    /// It can change in System Settings at any time.
    func look() async {
        guard isActive else { return }
        permission = switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    /// From Settings.
    func allow() {
        if permission == .notAsked { Task { await ask() } }
        else if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")") { NSWorkspace.shared.open(url) }
    }

    private func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: .alert)
        await look()
    }

    /// Whoever just took notes of a call knows what the question is about. At the first launch there are enough others.
    private func askAfterCall() async {
        var wasListening = false
        for await state in Observations({ [model] in model.session.state }) {
            if state == .listening { wasListening = true }
            guard state == .idle, wasListening else { continue }
            wasListening = false
            if isOn, permission == .notAsked { await ask() }
        }
    }

    // MARK: The notification

    private func text(_ appID: String) -> MeetingOfferText? {
        NSRunningApplication.runningApplications(withBundleIdentifier: appID).first?.localizedName
            .map { MeetingOfferText(app: $0, isPrivate: model.setup.provider == .private, agentsReadPrivate: AgentAccess.readsPrivateCalls(of: Bundle.main.bundleIdentifier)) }
    }

    private func show(_ appID: String) {
        guard let text = text(appID) else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.categoryIdentifier, content.userInfo) = (text.title, text.body, Self.note, [Self.app: appID])
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.note, content: content, trigger: nil))
    }

    private func withdraw() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.note])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.note])
    }

    private func clicked(_ appID: String, said body: String) async {
        if model.session.state == .idle { model.selection = nil }
        CleanExit.openMain()
        NSApp.activate()
        // The call may be over, or another AI picked since. Then what it said no longer holds, and the user decides in the window.
        guard await MeetingWatch.isOnCall(appID), text(appID)?.body == body else { return }
        await model.start(in: appID)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let content = response.notification.request.content, isClick = [Self.take, UNNotificationDefaultActionIdentifier].contains(response.actionIdentifier)
        if isClick, let appID = content.userInfo[Self.app] as? String {
            let body = content.body
            Task { @MainActor in await clicked(appID, said: body) }
        }
        done()
    }

    /// Also while Baruch is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void) {
        show([.banner, .list])
    }
}
