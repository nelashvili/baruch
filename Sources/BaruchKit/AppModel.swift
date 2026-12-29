import AppKit
import AVFoundation
import BaruchCore
import BaruchNotes
import BaruchUI
import CoreGraphics
import Observation
import UniformTypeIdentifiers
import Synchronization

/// What a host may want to hear about. All called on the main thread.
public struct CallEvents {
    public var began: @MainActor (_ call: UUID) -> Void = { _ in }
    /// The user's own lines come some 3 seconds late, when it is sure they aren't the other side heard from the speakers.
    public var lineFinished: @MainActor (_ call: UUID, BaruchUI.TranscriptLine) -> Void = { _, _ in }
    /// Before the final notes. Nothing is saved of a call in which nobody spoke.
    public var ended: @MainActor (_ call: UUID) -> Void = { _ in }
    /// The final notes are saved. They can also come days later, when the user asks again after a failure.
    public var notesReady: @MainActor (SavedCall) -> Void = { _ in }
    /// They couldn't be written, and why. After `ended`, a saved call gets this or `notesReady`.
    public var notesFailed: @MainActor (_ call: UUID, _ why: String) -> Void = { _, _ in }
    /// The user named a speaker of the call going on, or of one still kept here, such as one that just ended. Lines and notes from
    /// here have the new name from now on; what the host already took has the old one. `was` is the name as it was shown,
    /// `TranscriptLine.unnamed` for a line of the other side without one.
    public var speakerRenamed: @MainActor (_ call: UUID, _ was: String, _ name: String) -> Void = { _, _, _ in }
    /// Whether the host may look for help with what is said, to show with `AppModel.showHelp(_:call:)`: Proactive mode is on, and
    /// the AI of this call is the host's own. Otherwise the words must not go to the host's AI. Told right after `began` and
    /// whenever it changes, until `ended`.
    /// Turning Proactive mode off also takes the help on screen away.
    public var helpWanted: @MainActor (_ call: UUID, _ wanted: Bool) -> Void = { _, _ in }
    /// Opens the host's settings, where its AI is set up. Nil shows no button for it. Set it before the window.
    public var openAssistantSettings: (@MainActor () -> Void)?
}

/// What the windows show: the call in progress, the saved ones, and everything set up before a call.
@MainActor @Observable
public final class AppModel {
    public let session: CallSession
    let library: CallLibrary
    /// Past calls that the host keeps in its own way, in place of the library's.
    public let hostCalls: HostCalls?
    /// What the host wants to hear about.
    @ObservationIgnored public var events = CallEvents()
    /// A test run of the app: nothing is asked, listed or loaded by itself.
    package var isUnattended = false

    /// What the form before a call shows. Fill it in to prepare a call that the user starts.
    public var setup: CallSetup {
        didSet {
            remember()
            choose(\.looksThingsUp, \.looksThingsUp, CallSession.lookupsKey, before: oldValue)
            choose(\.searchesWeb, \.searchesWeb, CallSession.webKey, before: oldValue)
            choose(\.isProactive, \.answersAutomatically, CallSession.proactiveKey, before: oldValue)
            choose(\.translatesWithAssistant, \.translatesWithAssistant, CallSession.translationKey, before: oldValue)
            // Whoever leaves Claude would have forgotten it by the time they come back.
            if setup.isClaudeUnlocked, setup.provider != .claude { setup.isClaudeUnlocked = false }
            if setup.isClaudeUnlocked != oldValue.isClaudeUnlocked {
                defaults.set(setup.isClaudeUnlocked, forKey: Self.unlockedKey)
                unlocking.isOn = setup.isClaudeUnlocked
                if !setup.isClaudeUnlocked { session.stopAccountLookups() }
            }
            if setup.provider != oldValue.provider {
                if !isLive { Usage.provider = setup.provider.usage }  // The call going on keeps the AI it began with.
                Usage.tell(.settingChanged, [.setting: .name(UsageSetting.provider), .provider: setup.provider.usage, .duringCall: .flag(isLive)])
                defaults.set(setup.provider.rawValue, forKey: "provider")
                account = .checking
                setup.model = Self.storedModel(of: setup.provider)
                Task { await checkAccount() }
            } else if setup.model != oldValue.model, setup.model != Self.storedModel(of: setup.provider) {
                defaults.set(setup.model, forKey: Self.modelKey(setup.provider))
                goneModel = nil
            }
        }
    }
    /// The call on screen: a saved one, the one in progress, or nil for a new one. Nil too while several are selected.
    public var selection: UUID? {
        get { selected.count == 1 ? selected.first : nil }
        set { selected = newValue.map { [$0] } ?? [] }
    }
    var selected: Set<UUID> = [] {
        didSet {
            guard selected != oldValue else { return }
            deleteProblem = nil
            if let call = renameProblem?.call, oldValue.contains(call), !selected.contains(call) { renameProblem = nil }
        }
    }
    /// Why what is selected is still there after the user deleted it.
    private(set) var deleteProblem: Problem?
    private var renameProblem: (call: UUID, problem: Problem)?
    /// The user picked these in the list.
    func choose(_ calls: Set<UUID>) {
        if calls.count == 1, calls != selected, calls.first != ongoing?.id { Usage.tell(.pastCallOpened) }
        selected = calls
    }

    var search = "" {
        didSet { if search != oldValue, !query(search).isEmpty { hostCalls?.actions.search(query(search)) }
            if query(oldValue).isEmpty, !query(search).isEmpty { Usage.tell(.searchUsed) } }
    }
    /// The calls the user is asked about, and the title of the first.
    var deleting: (ids: Set<UUID>, title: String)?
    var showsHebrewSetup = false {
        didSet { if showsHebrewSetup, !oldValue { Usage.tell(.hebrewOffer, [.step: .name(UsageStep.shown)]) } }
    }

    /// What the user gave for the next call, or for the one going on.
    let shelf = FileShelf()

    private(set) var account = BaruchUI.ClaudeAccount.checking
    private(set) var permissionProblems: [Problem] = []
    private(set) var hebrew = HebrewSetup(hasWhisper: HebrewModel.hasWhisper, download: HebrewModel.isDownloaded ? .done : .notStarted)
    /// The app that seems to have the call, kept up to date by `watchApps`.
    private(set) var automaticApp: AutomaticApp?
    /// The user pressed Start before there was a call.
    public private(set) var isWaiting = false
    /// Apps that use sound but can't be recorded, so the list isn't read again for them every time.
    @ObservationIgnored private var unlisted: Set<String> = []
    /// Why the last call left nothing behind.
    private var notice: String?
    /// Whether any call so far had Hebrew in it, for users who have no Hebrew keyboard.
    private var heardHebrew = HostSettings.defaults.bool(forKey: Key.heardHebrew)
    @ObservationIgnored private var download: Task<Void, Never>?

    private enum Key {
        /// Set once the user started without the permission to record apps, so opening the window doesn't ask for it again.
        static let goesWithoutApps = "goesWithoutApps"
        static let app = "meetingApp", language = "language", userName = "userName", setupDone = "setupDone"
        /// Set once a call had Hebrew in it.
        static let heardHebrew = "heardHebrew", openedBefore = "openedBefore"
    }
    private var defaults: UserDefaults { HostSettings.defaults }

    /// `store` nil keeps calls in memory only. `assistant` is the host's own AI, which `Brand.assistantName` names. It is asked
    /// unless the user chose another. With `hostCalls` past calls are the host's, and `store` should be nil.
    public convenience init(store: (any CallStore)?, assistant: HostAssistant? = nil, hostCalls: HostCalls? = nil) {
        let unlocking = Unlocking(), missing = MissingModels()
        let library = CallLibrary(store: store) {
            if let command = ClaudeCLI.Provider(rawValue: Self.picked.rawValue) {
                let stored = Self.storedModel(of: Self.picked)
                // Without a list the choice is taken at its word. If it isn't there, the first request says so.
                var cli = try await ClaudeCLI.find(provider: command, model: ModelLists.shared[command].map { command.model(for: stored, in: $0).model.id } ?? stored)
                cli.onMissingModel = { model in Task { @MainActor in missing.told?(command, model) } }
                cli.isUnlocked = { unlocking.isOn }
                return cli
            }
            guard let assistant else { throw ClaudeError.notInstalled }
            return assistant
        }
        self.init(session: CallSession(library: library), library: library, hostCalls: hostCalls, unlocking: unlocking)
        missing.told = { [weak self] in self?.isMissing($1, of: $0) }
    }

    init(session: CallSession, library: CallLibrary, hostCalls: HostCalls? = nil, unlocking: Unlocking = .init()) {
        self.unlocking = unlocking
        (self.session, self.library, self.hostCalls) = (session, library, hostCalls)
        let defaults = HostSettings.defaults
        WindowPlace.defaults = defaults
        // Whole before it is assigned: a later change would be saved as the user's choice, also when it came from a launch argument.
        var setup = CallSetup(language: defaults.string(forKey: Key.language).flatMap(LanguageSetting.init).flatMap { HostSettings.languages.contains($0) ? $0 : nil } ?? HostSettings.languages.first ?? .automatic,
                          userName: defaults.string(forKey: Key.userName) ?? NSFullUserName())
        setup.provider = Self.picked
        setup.model = Self.storedModel(of: setup.provider)
        (setup.looksThingsUp, setup.searchesWeb, setup.isProactive) = (session.looksThingsUp, session.searchesWeb, session.answersAutomatically)
        setup.translatesWithAssistant = session.translatesWithAssistant
        if setup.provider != .claude { defaults.removeObject(forKey: Self.unlockedKey) }  // As when another AI is picked.
        setup.isClaudeUnlocked = defaults.bool(forKey: Self.unlockedKey) && setup.provider == .claude
        unlocking.isOn = setup.isClaudeUnlocked
        self.setup = setup
        Usage.provider = setup.provider.usage
        shelf.onChange = { [weak session] in session?.files = $0 }
        session.onBegin = { [weak self] in self?.callBegan() }
        session.onLine = { [weak self] line in
            guard let self, let id = self.session.callID else { return }
            events.lineFinished(id, self.session.shown(line))
        }
        session.onAnswersSwitch = { [weak self] in self?.tellHelpWanted() }
        session.onEnd = { [weak self] in
            self?.callEnded()
            self?.lookForVoice()
        }
        library.onNotes = { [weak self] in self?.events.notesReady($0) }
        library.onFailure = { [weak self] id, error in
            guard let self else { return }
            events.notesFailed(id, error.message(for: command))
        }
    }

    nonisolated static let unlockedKey = "claudeUnlocked"
    /// Always what the switch shows. Read each time `claude` starts, so a change also holds for the call going on.
    final class Unlocking: Sendable {
        private let state = Mutex(false)
        var isOn: Bool { get { state.withLock { $0 } } set { state.withLock { $0 = newValue } } }
    }
    @ObservationIgnored let unlocking: Unlocking

    /// Who writes the notes: the user's choice, or else the first one offered.
    nonisolated private static var picked: AssistantProvider {
        let defaults = HostSettings.defaults
        return .picked(stored: defaults.string(forKey: "provider"), useCodex: defaults.bool(forKey: "useCodex"))
    }

    // MARK: Models

    nonisolated static func modelKey(_ provider: AssistantProvider) -> String { "model." + provider.rawValue }
    nonisolated private static func storedModel(of provider: AssistantProvider) -> String? { HostSettings.defaults.string(forKey: modelKey(provider)) }

    /// What each program listed, for as long as the app runs.
    final class ModelLists: Sendable {
        static let shared = ModelLists()
        private let lists = Mutex<[ClaudeCLI.Provider: [AssistantModel]]>([:])
        subscript(provider: ClaudeCLI.Provider) -> [AssistantModel]? {
            get { lists.withLock { $0[provider] } }
            set { lists.withLock { $0[provider] = newValue } }
        }
    }
    @MainActor private final class MissingModels {
        var told: ((ClaudeCLI.Provider, String) -> Void)?
        nonisolated init() {}
    }

    private var listed: [ClaudeCLI.Provider: [AssistantModel]] = [:]
    /// Not offered although they are listed: a request found out that the account doesn't have them.
    private var missing: [ClaudeCLI.Provider: Set<String>] = [:]
    private func offered(_ provider: ClaudeCLI.Provider) -> [AssistantModel] {
        (listed[provider] ?? provider.knownModels).filter { missing[provider]?.contains($0.id) != true }
    }
    /// The user's choice that turned out not to be there, until they pick again.
    private var goneModel: (provider: ClaudeCLI.Provider, name: String)?

    public var models: ModelOptions {
        guard let command else { return .init() }
        let list = offered(command)
        return .init(choices: list.map { .init(id: $0.id, name: $0.name) }, used: command.model(for: setup.model, in: list).model.id,
                     gone: goneModel?.provider == command ? goneModel?.name : nil)
    }

    /// Asks the program that is picked what models it has.
    public func listModels() async {
        guard let command, command.listsModels, let cli = try? await library.findAssistant() as? ClaudeCLI, cli.provider == command, let list = await cli.listModels() else { return }
        offer(list, of: command)
    }

    func offer(_ list: [AssistantModel], of provider: ClaudeCLI.Provider) {
        ModelLists.shared[provider] = list
        listed[provider] = list
        guard let stored = AssistantProvider(rawValue: provider.rawValue).flatMap(Self.storedModel), provider.model(for: stored, in: list).isGone else { return }
        dropChoice(stored, of: provider)
    }

    /// A request found out that the account doesn't have this model.
    func isMissing(_ model: String, of provider: ClaudeCLI.Provider) {
        let before = offered(provider)
        missing[provider, default: []].insert(model)
        guard let stored = AssistantProvider(rawValue: provider.rawValue).flatMap(Self.storedModel), provider.model(for: stored, in: before).model.id == model else { return }
        dropChoice(stored, of: provider)
    }

    /// Back to the default, and the user is told.
    private func dropChoice(_ model: String, of provider: ClaudeCLI.Provider) {
        defaults.removeObject(forKey: "model." + provider.rawValue)
        if command == provider { setup.model = nil }
        goneModel = (provider, provider.knownModels.first { $0.id == model }?.name ?? model)
    }

    /// Whether a description of the user's voice is kept. Looked at when Settings opens, since a call can teach it.
    public private(set) var hasVoice = false
    public func lookForVoice() { hasVoice = session.hasStoredVoice }
    public func forgetVoice() {
        session.forgetMyVoice()
        lookForVoice()
    }

    /// The command in use. Nil is the host's assistant.
    private var command: ClaudeCLI.Provider? { .init(rawValue: setup.provider.rawValue) }

    /// What the session had before the user changed it for the call going on.
    @ObservationIgnored private var usual: [ReferenceWritableKeyPath<CallSession, Bool>: Bool] = [:]

    /// A choice for every call, the one going on included.
    private func choose(_ choice: KeyPath<CallSetup, Bool>, _ path: ReferenceWritableKeyPath<CallSession, Bool>, _ key: String, before: CallSetup) {
        let value = setup[keyPath: choice]
        guard value != before[keyPath: choice] else { return }
        defaults.set(value, forKey: key)
        usual[path] = nil
        tellSetting(path, value)
        session[keyPath: path] = value
    }

    private func setForThisCall(_ path: ReferenceWritableKeyPath<CallSession, Bool>, _ value: Bool) {
        guard isLive else { return }  // A menu can stay open after the call.
        if usual[path] == nil { usual[path] = session[keyPath: path] }
        if session[keyPath: path] != value { tellSetting(path, value) }
        session[keyPath: path] = value
    }

    private func tellSetting(_ path: ReferenceWritableKeyPath<CallSession, Bool>, _ value: Bool) {
        let setting: UsageSetting = switch path {
        case \.looksThingsUp: .looksThingsUp
        case \.searchesWeb: .searchesWeb
        case \.translatesWithAssistant: .translatesWithAI
        default: .proactive
        }
        Usage.tell(.settingChanged, [.setting: .name(setting), .isOn: .flag(value), .duringCall: .flag(isLive)])
    }

    private func remember() {
        defaults.set(setup.language.rawValue, forKey: Key.language)
        defaults.set(setup.userName, forKey: Key.userName)
    }

    func open() async {
        // Whoever isn't asked isn't marked as asked either, so a Hebrew keyboard added later brings the question.
        showsHebrewSetup = HostSettings.offersHebrewAtFirst && !defaults.bool(forKey: Key.setupDone) && HebrewUse.isLikely
        await library.load()
        isLoaded = true
        tellOpened()
    }

    // MARK: Before a call

    /// When a new call comes on screen.
    func openSetup() async {
        await refresh(mayAsk: !defaults.bool(forKey: Key.goesWithoutApps))
        isRefreshed = !Task.isCancelled
        tellOpened()
    }

    @ObservationIgnored private var isOpenTold = false
    @ObservationIgnored private var isRefreshed = false
    @ObservationIgnored private var isLoaded = false
    /// Once each time the app runs, when the saved calls, the permissions and the login are known.
    private func tellOpened() {
        guard !isOpenTold, isRefreshed, isLoaded else { return }
        isOpenTold = true
        var isSignedIn = false
        if case .signedIn = account { isSignedIn = true }
        Usage.tell(.appOpened, [
            .isFirst: .flag(library.calls.isEmpty && !defaults.bool(forKey: Key.openedBefore)), .savedCalls: .name(UsageAmount(library.calls.count)),
            .hebrewKeyboard: .flag(HebrewUse.hasKeyboard), .hebrewModel: .flag(HebrewModel.isReady),
            .mayRecordApps: .flag(!permissionProblems.contains(.screenRecordingPermission)),
            .mayUseMicrophone: .flag(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized),
            .provider: setup.provider.usage, .signedIn: .flag(isSignedIn),
        ])
        defaults.set(true, forKey: Key.openedBefore)
    }

    /// Looks again at everything that can change outside the app. Without permission, listing the apps makes macOS ask for it,
    /// so `mayAsk` is false when nobody clicked anything; closing that question would otherwise bring it right back.
    func refresh(mayAsk: Bool = true) async {
        hebrew.hasWhisper = HebrewModel.hasWhisper
        if mayAsk || CGPreflightScreenCaptureAccess() { await session.refreshApps() }
        permissionProblems = []
        if !CGPreflightScreenCaptureAccess() { permissionProblems.append(.screenRecordingPermission) }
        if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) { permissionProblems.append(.microphonePermission) }
        await checkAccount()
        if let command, command.listsModels, ModelLists.shared[command] == nil { Task { await listModels() } }
    }

    /// Runs while the choice of app is on screen.
    package func watchApps() async {
        while !Task.isCancelled {
            if session.state == .idle { await findApp() }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func findApp() async {
        let uses = await MeetingAppFinder.current()
        let missing = Set(uses.keys).subtracting(session.apps.map(\.bundleIdentifier))
        if !missing.isSubset(of: unlisted), CGPreflightScreenCaptureAccess() {  // Opened after the list was made.
            await session.refreshApps()
            unlisted = missing.subtracting(session.apps.map(\.bundleIdentifier))
        }
        let found = MeetingAppFinder.pick(from: uses, running: session.apps.map(\.bundleIdentifier), last: defaults.string(forKey: Key.app))
        if found != automaticApp { automaticApp = found }
    }

    /// For the menu bar: only an app that has the microphone is likely to be on a call.
    package var appOnCall: MeetingApp? {
        guard let automaticApp, automaticApp.reason == .microphone else { return nil }
        return preCall.apps.first { $0.id == automaticApp.id }
    }

    /// The login is only ever shown on screen.
    private func checkAccount() async {
        let provider = setup.provider
        let result: BaruchUI.ClaudeAccount
        do {
            let found = try await library.findAssistant().account()
            result = found.isLoggedIn
                ? .signedIn(name: found.email ?? found.organization ?? String(localized: "Logged in"), detail: found.plan?.capitalized) : .notLoggedIn
        } catch ClaudeError.notInstalled {
            result = .notInstalled
        } catch ClaudeError.unavailable(let reason) {
            result = .unavailable(reason)
        } catch {
            result = .notLoggedIn
        }
        if provider == setup.provider { account = result }
    }

    var preCall: PreCall {
        var problems = permissionProblems
        if account == .notInstalled { problems.append(Problem(.notInstalled, from: command)) }
        if account == .notLoggedIn { problems.append(Problem(.notLoggedIn, from: command)) }
        if case .unavailable(let reason) = account { problems.append(.transcriptOnly(reason)) }
        // With the permission missing, the list fails too and the banner above already says why.
        if !permissionProblems.contains(.screenRecordingPermission), let error = session.appListError { problems.append(.other(error)) }
        if session.callID == nil, let error = session.error { problems.append(.other(error)) }
        if let gone = models.gone {
            problems.append(.failure(title: String(localized: "\(gone) isn't available"), detail: String(localized: "\(models.usedName) writes the notes and answers instead. You can pick another model in Settings.")))
        }
        if let notice { problems.append(.failure(title: String(localized: "Nothing was kept of the last call"), detail: notice)) }
        if let problem = library.problem { problems.append(.other(problem)) }
        var form = PreCall(apps: session.apps.map { app in
            MeetingApp(id: app.bundleIdentifier, name: app.applicationName,
                       icon: NSRunningApplication(processIdentifier: app.processID)?.icon)
        }, automaticApp: automaticApp, account: account, problems: problems, hebrewModelReady: hebrew.hasWhisper && hebrew.download == .done, heardHebrew: heardHebrew, languages: HostSettings.languages, isStarting: session.state == .preparing, isWaiting: isWaiting)
        if !isLive { (form.files, form.typedFiles) = (shelf.shown, shelf.typed) }  // Then they are those of the call.
        return form
    }

    /// Whether anything goes on that would be lost if the host let go of this now: a call or the wait for one, notes being
    /// written, or the Hebrew model on its way.
    public var isBusy: Bool {
        var isDownloading = false
        if case .running = hebrew.download { isDownloading = true }
        return session.state != .idle || isWaiting || !library.writing.isEmpty || isDownloading
    }

    /// Whether something was typed or added for the next call. It isn't saved anywhere.
    package var hasDraft: Bool { !setup.participants.isEmpty || !setup.background.isEmpty || !shelf.shown.isEmpty }

    /// Asked of macOS now, unlike `appOnCall`, which is only kept up to date while something shows it.
    package static func isAnyAppUsingMicrophone() async -> Bool { await MeetingAppFinder.current().values.contains { $0.microphone } }

    /// Starts a call as if the user filled in the form and pressed Start. What is nil stays as the user has it; an `app`
    /// (bundle ID) of nil is the one that seems to be on a call, and waits for one if there is none. Returns once the call
    /// runs, failed (`session.error`) or was given up. Does nothing during a call. With `microphoneOnly` it hears the
    /// microphone and no app, for people in a room or a user who refused the permission to record apps, and doesn't wait.
    public func start(app: String? = nil, microphoneOnly: Bool = false, language: LanguageSetting? = nil, participants: [String] = [], background: String = "",
                      userName: String? = nil) async {
        guard session.state == .idle else { return }
        fill(app: app, microphoneOnly: microphoneOnly, language: language, participants: participants, background: background, userName: userName)
        if !isWaiting { await pressStart() }  // Otherwise the wait goes on with this setup.
    }

    func fill(app: String?, microphoneOnly: Bool = false, language: LanguageSetting?, participants: [String], background: String, userName: String?) {
        var setup = setup
        setup.appID = app
        setup.microphoneOnly = microphoneOnly
        if let language { setup.language = language }
        if let userName { setup.userName = userName }
        // "Levi, Dana" is one person.
        setup.participants = participants.map { Self.names(in: $0).joined(separator: " ") }.joined(separator: ", ")
        setup.background = background
        self.setup = setup
    }

    /// Ends the call, or the wait for one. Returns when the final notes are written or failed. A call that is still getting
    /// ready is given up without a trace, which can take a few seconds.
    public func stop() async {
        isWaiting = false
        await session.stop()
    }

    /// What the host filled in by itself, to tell it from what the user typed.
    @ObservationIgnored private var suggested = (participants: "", background: "")

    /// Fills in who is on the call and what it is about, for the user to start. It takes the place of the last suggestion;
    /// what the user typed or changed stays. Empty takes the last suggestion away.
    public func suggest(participants: [String], background: String) {
        guard session.state == .idle else { return }
        // "Levi, Dana" is one person.
        let names = participants.map { Self.names(in: $0).joined(separator: " ") }.joined(separator: ", ")
        if [suggested.participants, ""].contains(setup.participants) { setup.participants = names }
        if [suggested.background, ""].contains(setup.background) { setup.background = background }
        suggested = (names, background)
    }

    /// More background that took longer to find, for the form or for the call that began from it.
    public func suggest(moreBackground text: String) {
        guard session.state == .idle else { return session.addBackground(text) }
        let isUntouched = setup.background == suggested.background
        setup.background = CallNotes.join(setup.background, text)
        if isUntouched { suggested.background = setup.background }
    }

    package func pressStart() async {
        guard session.state == .idle else { return }
        if isWaiting {  // The same button cancels.
            isWaiting = false
            return
        }
        let appID = setup.appID ?? automaticApp?.id
        guard setup.microphoneOnly || appID != nil else { return await startWithCall() }
        notice = nil
        shelf.check(setup.background)
        session.appID = appID
        session.usesOnlyMicrophone = setup.microphoneOnly
        session.languageChoice = LanguageChoice(rawValue: setup.language.rawValue) ?? .automatic
        session.userName = setup.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        session.participants = Self.names(in: setup.participants)
        session.background = setup.background.trimmingCharacters(in: .whitespacesAndNewlines)
        let pressed = ContinuousClock.now, files = shelf.shown.count
        await session.start()
        guard session.state == .listening, let id = session.callID else { return await refresh(mayAsk: !setup.microphoneOnly) }
        Usage.tell(.callStarted, [
            .app: .name(session.microphoneOnly != nil ? UsageApp.microphone : UsageApp(appID ?? "")), .language: setup.language.usage, .provider: setup.provider.usage,
            .secondsToStart: .number(Int((ContinuousClock.now - pressed).components.seconds)), .proactive: .flag(session.answersAutomatically),
            .looksThingsUp: .flag(session.looksThingsUp), .searchesWeb: .flag(session.searchesWeb), .translatesWithAI: .flag(session.translatesWithAssistant),
            .hasNames: .flag(!session.participants.isEmpty), .hasBackground: .flag(!session.background.isEmpty), .files: .rough(files),
        ])
        selection = id
        if let reason = session.microphoneOnly { if reason == .noPermission { defaults.set(true, forKey: Key.goesWithoutApps) } }
        else { defaults.set(appID, forKey: Key.app) }
        // The next call is about something else, maybe in another app.
        setup.appID = nil
        setup.microphoneOnly = false
        setup.participants = ""
        setup.background = ""
    }

    /// The way on without the permission to record apps.
    func startMicrophoneOnly() async {
        isWaiting = false
        setup.microphoneOnly = true
        await pressStart()
    }

    /// Waits for an app to be on a call, then starts. Goes on when the window is closed.
    private func startWithCall() async {
        isWaiting = true
        var heard: AutomaticApp?
        while isWaiting, session.state == .idle {
            await findApp()
            // A single sound may be a notification, so that has to last until the next look.
            let isCall = setup.appID != nil || setup.microphoneOnly || automaticApp?.reason == .microphone || automaticApp != nil && automaticApp == heard
            if isWaiting, isCall {
                isWaiting = false
                return await pressStart()
            }
            heard = automaticApp
            try? await Task.sleep(for: .seconds(2))
        }
        isWaiting = false
    }

    static func names(in text: String) -> [String] {
        text.split { ",;،".contains($0) || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: During a call

    /// For `SettingsView`: the call going on has Claude Code, whatever is picked for the next.
    public var callUsesClaude: Bool { isLive && callProvider == .claude }
    var isLive: Bool { session.callID != nil && (session.state == .listening || session.state == .stopping) }

    private var status: CallStatus {
        switch session.state {
        case .preparing: .preparing
        case .listening: .listening
        case .idle, .stopping: .finishing
        }
    }

    private var title: String { library.call(session.callID)?.title ?? (session.participants.isEmpty ? session.appName
        : SavedCall.title(app: session.appName, participants: session.participants, microphoneOnly: session.microphoneOnly != nil)) }
    private var clock: CallClock { CallClock(runningSince: session.began) }

    package var ongoing: OngoingCall? {
        guard isLive, let id = session.callID else { return nil }
        return OngoingCall(id: id, title: title, status: status, clock: clock)
    }

    package var liveCall: LiveCall? {
        guard isLive else { return nil }
        var problems: [Problem] = []
        if session.silenceWarning != nil { problems.append(.noSound(session.appName)) }
        if session.isMicrophoneMissing { problems.append(.noMicrophone) }
        if let problem = sessionProblem { problems.append(problem) }
        if let renameProblem, renameProblem.call == session.callID { problems.append(renameProblem.problem) }
        // Without Proactive mode nothing goes by itself, so nothing is paused either.
        let pause = session.state == .listening && session.answersAutomatically ? session.notes?.pause : nil
        if let pause { problems.append(Problem(pause)) }
        if pause?.isOnlyLookups != false, let error = session.notesError { problems.append(Problem(error, from: command)) }
        if let problem = library.problem { problems.append(.other(problem)) }
        let notes = session.notes
        var call = LiveCall(
            title: title, language: LanguageSetting(rawValue: session.languageChoice.rawValue) ?? .automatic,
            detectedLanguage: SpokenLanguage(rawValue: session.language.rawValue), status: status, clock: clock,
            answers: notes?.answers.map { SuggestedAnswer($0, from: command) } ?? [], currentAnswerID: notes?.currentAnswerID, answersAutomatically: session.answersAutomatically,
            notes: notes.map { .init(followUps: $0.notes.followUps, summary: $0.notes.summary, decisions: $0.notes.decisions) } ?? .init(),
            notesUpdatedAt: session.notesUpdatedAt, isUpdatingNotes: notes?.isUpdatingNotes ?? false, hasClaude: notes != nil,
            transcript: session.transcript,
            problems: problems, microphoneOnly: session.microphoneOnly, knowsUserVoice: session.knowsUserVoice, endsAt: session.endsAt,
            catchingUp: CatchingUp(sound: session.backlog.sound, timeLeft: session.backlog.timeLeft, isOver: session.state == .stopping))
        call.lookups = notes?.lookups.shown.map { LookedUp($0, from: command) } ?? []
        // Of the assistant this call began with, whatever is picked for the next.
        call.lookupPlaces = notes.map { LookupPlaces($0.lookups.possible) } ?? .init()
        call.help = shownHelp
        call.usesHostAssistant = callProvider == .host
        call.files = shelf.shown
        call.translation = LiveTranslation(
            language: session.translator.into.flatMap { LanguageSetting(rawValue: $0.rawValue) }, isShown: session.showsTranslation,
            choices: session.languageChoice == .automatic && HostSettings.languages.contains(.hebrew) ? [.hebrew, .english] : [],
            // Claude may make the download needless, so nobody is asked for it before that is known.
            state: (callProvider == .claude && session.mayGetTranslator ? nil : session.translator.neededDownload).map { .needsDownload(from: $0.from, to: $0.to) } ?? .ready,
            questions: session.translator.questions)
        (call.looksThingsUp, call.searchesWeb) = (session.looksThingsUp, session.searchesWeb)
        return call
    }

    var levels: AudioLevels { AudioLevels(me: session.level[.me] ?? 0, them: session.level[.them] ?? 0) }

    var liveActions: LiveCallActions {
        var actions = LiveCallActions(
            stop: { [self] in Task { await stop() } },
            answerNow: { [self] in
                session.tally.asked += 1
                session.notes?.answerNow()
            },
            updateNotes: { [self] in Task { await session.notes?.updateNotes() } },
            answerAutomatically: { [self] in setForThisCall(\.answersAutomatically, $0) },
            copy: { Self.copy($0) },
            fix: { [self] in fix($0) },
            keepListening: { [self] in session.keepListening() })
        actions.lookUp = { [self] in session.notes?.lookups.lookUpNow() }
        actions.setLooksThingsUp = { [self] in setForThisCall(\.looksThingsUp, $0) }
        actions.files = fileActions
        actions.renameSpeaker = { [self] was, name in if let id = session.callID { renameSpeaker(was, to: name, in: id) } }
        actions.hideHelp = { [self] in hideHelp() }
        actions.setSearchesWeb = { [self] in setForThisCall(\.searchesWeb, $0) }
        actions.translate = { [self] in session.translate(to: $0.flatMap { CallLanguage(rawValue: $0.rawValue) }) }
        actions.translationDownloaded = { [self] in session.translator.downloaded() }
        return actions
    }

    private func callBegan() {
        (help, hiddenHelp, toldHelpWanted, callProvider) = ("", ([], nil), nil, setup.provider)
        Usage.provider = setup.provider.usage
        isCallTold = true
        if let id = session.callID { events.began(id) }
        tellHelpWanted()
        WindowPlace.callBegan()
    }

    // MARK: Help from the host

    private var help = ""
    /// What the user put away in this call, and the last of it, which may have been half written.
    private var hiddenHelp: (items: Set<String>, last: String?) = ([], nil)
    /// Of the call going on, whatever is picked for the next.
    private var callProvider = AssistantProvider.claude
    @ObservationIgnored private var toldHelpWanted: Bool?

    /// What the host found that helps in the call going on, as Markdown: all of it each time, in place of what it said before.
    /// Empty takes it away. It is only shown: nobody said it, so notes and answers never see it, and it isn't kept. Ignored for
    /// any other call, and while Proactive mode is off.
    public func showHelp(_ text: String, call: UUID) {
        guard session.state == .listening, call == session.callID, session.answersAutomatically else { return }
        help = text
    }

    private var shownHelp: String { HelpItems(help).without(hiddenHelp.items, growing: hiddenHelp.last) }

    private func hideHelp() {
        let items = HelpItems(help).texts
        hiddenHelp = (hiddenHelp.items.union(items), items.last)
    }

    private func tellHelpWanted() {
        guard session.state == .listening, let id = session.callID else { return }
        if !session.answersAutomatically { help = "" }
        let wanted = session.answersAutomatically && callProvider == .host
        guard wanted != toldHelpWanted else { return }
        toldHelpWanted = wanted
        events.helpWanted(id, wanted)
    }

    // MARK: Naming a speaker

    /// Everyone shown as `was` in a call. The host does it for the calls it keeps, once their notes have left here.
    func renameSpeaker(_ was: String, to name: String, in id: UUID) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name != was, !BaruchUI.TranscriptLine.isReserved(name) else { return }
        if renameProblem?.call == id { renameProblem = nil }
        if let hostCalls, hostCalls.call(id) != nil, id != ongoing?.id, !library.writing.contains(id) { return hostCalls.actions.renameSpeaker?(id, was, name) ?? () }
        let inSession = id == session.callID && session.renameSpeaker(was, to: name)
        let inLibrary = !(id == ongoing?.id) && library.renameSpeaker(id, was, to: name)
        if inSession || inLibrary { events.speakerRenamed(id, was, name) }
    }

    /// The host couldn't keep a name the user gave. The call says so, and why, until the user leaves it or gives another.
    public func couldNotRename(_ call: UUID, why: String) {
        renameProblem = (call, .failure(title: String(localized: "The name couldn't be changed"), detail: why))
    }

    /// What went wrong with the sound of the call.
    private var sessionProblem: Problem? {
        session.error.map { session.stoppedEarly ? .failure(title: String(localized: "Listening stopped"), detail: $0) : .other($0) }
    }

    /// Files for the next call, or the one going on, as if the user had picked them. They are read on this Mac and gone when
    /// that call ends. What the user chose in the host's own windows can come in here.
    public func addFiles(_ files: [URL]) { shelf.add(files) }

    var fileActions: FileActions { FileActions(add: { [self] in shelf.add($0) }, remove: { [self] in shelf.remove($0) }) }

    /// Only for what the user writes in the field: a path in it stands for the file.
    func typeBackground(_ text: String) {
        shelf.userTyped(text, over: setup.background, isDuringCall: isLive)
        setup.background = text
    }

    private func callEnded() {
        shelf.clear(notes: setup.background)
        help = ""
        for (path, value) in usual { session[keyPath: path] = value }
        usual = [:]
        WindowPlace.callEnded()
        // A line or two may be English that was misheard.
        if !heardHebrew, session.lines.count(where: { $0.isFinal && $0.language == .hebrew }) > 2 {
            heardHebrew = true
            defaults.set(true, forKey: Key.heardHebrew)
        }
        tellCallEnded(session.ending)
        if let id = session.callID { events.ended(id) }
        guard library.call(session.callID) == nil else { return }
        notice = [session.error, String(localized: "Nothing was said, so there is nothing to keep from this call.")].compactMap { $0 }.joined(separator: " ")
        if selection == session.callID { selection = nil }
    }

    /// Saves the call. Baruch may end right after, so the call counts as ended now. Can be called more than once.
    public func willQuit() {
        session.save()
        if isLive { tellCallEnded(.baruchQuit) }
    }

    /// Whether `Usage` knows that a call goes on.
    @ObservationIgnored private var isCallTold = false

    private func tellCallEnded(_ ending: CallTally.Ending) {
        guard isCallTold else { return }
        isCallTold = false
        var values = session.tally.values(ending: ending, began: session.began, isKept: library.call(session.callID) != nil)
        values[.hebrewModel] = .flag(HebrewModel.isReady)
        Usage.tell(.callEnded, values)
    }

    // MARK: Saved calls

    /// Every saved call that matches the search, newest first, without the one in progress.
    var pastCalls: [PastCall] { pastCalls(matching: search) }

    private func query(_ search: String) -> String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    package func pastCalls(matching search: String) -> [PastCall] {
        let query = query(search)
        let liveID = isLive ? session.callID : nil
        if let hostCalls { return hostCalls.pastCalls(matching: query).filter { $0.id != liveID } }
        return library.calls.compactMap { call in
            guard call.id != liveID, let found = query.isEmpty ? "" : call.match(query) else { return nil }
            return PastCall(id: call.id, title: call.title, appName: call.appName, date: call.began, duration: call.duration,
                            snippet: found.isEmpty ? nil : found,
                            status: library.writing.contains(call.id) ? String(localized: "Writing the notes…") : call.final == nil ? String(localized: "Final notes not written") : nil)
        }
    }

    /// The host's calls, whenever they changed. A selected one that is gone gives its place to the next.
    public func show(_ calls: [HostCall]) {
        guard let hostCalls, calls != hostCalls.list else { return }
        let before = pastCalls.map(\.id), ids = Set(calls.map(\.id))
        let gone = Set(hostCalls.list.map(\.id)).subtracting(ids)
        hostCalls.list = calls
        hostCalls.contents = hostCalls.contents.filter { ids.contains($0.key) }
        letGo(of: gone, from: before)
    }

    /// Of what was selected, the rest stays so. With nothing left the next call in the list as it was takes the place, or the
    /// one before it, or else a new call.
    private func letGo(of gone: Set<UUID>, from list: [UUID]) {
        let gone = gone.subtracting([ongoing?.id].compactMap { $0 }), deleted = selected.intersection(gone)
        guard !deleted.isEmpty else { return }
        let left = selected.subtracting(gone), place = list.firstIndex(where: deleted.contains) ?? 0
        let next = list[place...].first { !gone.contains($0) } ?? list[..<place].last { !gone.contains($0) }
        selected = left.isEmpty ? Set([next].compactMap { $0 }) : left
    }

    func report(_ id: UUID) -> CallReport? {
        var report = savedReport(id)
        if let renameProblem, id == renameProblem.call { report?.problem = renameProblem.problem }
        if let deleteProblem, id == selection { report?.problem = deleteProblem }
        return report
    }

    private func savedReport(_ id: UUID) -> CallReport? {
        // A call that just ended is the library's until the host has it.
        if var report = hostCalls?.report(id) {
            if id == session.callID, let problem = sessionProblem { report.problem = problem }
            return report
        }
        guard let call = library.call(id) else { return nil }
        // Of the lines as they were said: joined, a few single words would look like more than they are.
        let hasTranslation = call.transcript.contains { $0.translation != nil && BaruchUI.TranscriptLine.isSurelyAnotherLanguage($0.text) }
        let state: CallReport.State = if library.writing.contains(id) { .writing }
            else if call.final != nil { .ready }
            else if let failure = library.failures[id] { .failed(Problem(failure, from: command)) }
            else { .notWritten }
        var report = CallReport(
            id: id, title: call.title, appName: call.appName, date: call.began, duration: call.duration, state: state,
            problem: id == session.callID ? sessionProblem : nil,
            summary: call.final?.summary ?? call.notes.summary, decisions: call.final?.decisions ?? call.notes.decisions,
            actionItems: (call.final?.actionItems ?? []).enumerated().map { index, item in
                // The same id every time, or the rows would be rebuilt on each change.
                BaruchUI.ActionItem(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index >> 8 & 255), UInt8(index & 255))),
                                    task: item.task, owner: item.owner, due: item.due)
            },
            transcript: call.readable.map {
                var line = BaruchUI.TranscriptLine(id: $0.id, side: $0.isMe ? .me : .them, time: $0.time, text: $0.text, speaker: $0.name)
                line.translation = hasTranslation ? $0.translation : nil
                return line
            })
        report.lookups = (call.lookups ?? []).map { lookup in
            .init(id: lookup.id, query: lookup.query, place: lookup.isAboutCall == true ? .call : lookup.isFile == true ? .files : lookup.isWeb ? .web : .accounts, facts: lookup.facts.map { .init(text: $0.text, source: $0.source) })
        }
        report.files = call.files ?? []
        return report
    }

    func reportActions(_ id: UUID) -> CallReportActions {
        if let hostCalls, hostCalls.call(id) != nil { return hostActions(id, of: hostCalls) }
        var actions = CallReportActions(
            copy: { [self] in used(.copy); library.call(id).map(Self.copy) },
            email: { [self] in used(.email); if let url = library.call(id)?.email { NSWorkspace.shared.open(url) } },
            shared: { [self] in library.call(id)?.plainText ?? "" },
            exportMarkdown: { [self] in export(id) },
            retry: { [self] in
                used(.retry)
                if !isLive { Usage.provider = setup.provider.usage }
                Task { await library.writeNotes(for: id) } },
            delete: { [self] in askToDelete([id]) },
            rename: { [self] in library.rename(id, to: $0) },
            fix: { [self] in fix($0) })
        actions.renameSpeaker = { [self] in renameSpeaker($0, to: $1, in: id) }
        return actions
    }

    private func hostActions(_ id: UUID, of calls: HostCalls) -> CallReportActions {
        var actions = CallReportActions(
            copy: {}, email: { calls.notes(id).flatMap { SavedCall.email(calls.report(id)?.title ?? "", $0.plain) }.map { _ = NSWorkspace.shared.open($0) } },
            shared: { calls.notes(id)?.plain ?? "" },
            exportMarkdown: { if let call = calls.call(id), let text = calls.markdown(id) { Self.export(text, as: SavedCall.fileName(calls.title(call), call.date)) } },
            retry: { calls.actions.writeNotes(id) },
            delete: { [self] in askToDelete([id]) }, rename: nil, fix: { [self] in fix($0) })
        actions.copyTab = { tab in
            switch tab {
            case .notes: if let notes = calls.notes(id) { Self.copy(notes.plain, html: notes.html) }
            case .transcript: Self.copy(calls.transcript(id))
            case .translation: Self.copy(calls.transcript(id, translated: true))
            case .ask: Self.copy(calls.answers(id))
            }
        }
        actions.ask = { calls.actions.ask(id, $0) }
        actions.translate = { calls.actions.translate(id) }
        if calls.actions.renameSpeaker != nil { actions.renameSpeaker = { [self] in renameSpeaker($0, to: $1, in: id) } }
        actions.regenerate = { calls.actions.writeNotes(id) }
        actions.showInFinder = { calls.actions.showInFinder(id) }
        actions.openFolder = { calls.actions.openFolder() }
        return actions
    }

    private func used(_ action: UsageAction) { Usage.tell(.reportUsed, [.action: .name(action)]) }

    /// Never the call in progress.
    func askToDelete(_ ids: Set<UUID>) {
        func title(_ id: UUID) -> String? { hostCalls?.call(id)?.title ?? library.call(id)?.title }
        let ids = ids.filter { $0 != ongoing?.id && title($0) != nil }
        if let first = ids.first, let title = title(first) { deleting = (ids, title) }
    }

    /// What deleting so many calls does, for the question.
    func consequence(of count: Int) -> String {
        let trash = count > 1 ? String(localized: "Their transcripts and notes go to the Trash. To get them back, choose Put Back there.")
            : String(localized: "Its transcript and notes go to the Trash. To get them back, choose Put Back there.")
        guard let note = hostCalls?.deleteNote else { return trash }
        return trash + "\n\n" + (count > 1 ? note.several : note.one)
    }

    func delete(_ ids: Set<UUID>) {
        used(.delete)
        let before = pastCalls.map(\.id)
        // Also of a host's: a call that just ended is still here, its notes on their way.
        let (kept, why) = library.delete(ids)
        if let hostCalls {
            letGo(of: ids.filter { hostCalls.call($0) == nil }, from: before)  // The host won't say that these are gone.
            return hostCalls.actions.delete(before.filter(ids.contains) + ids.subtracting(before))
        }
        letGo(of: ids.subtracting(kept), from: before)
        if let why { couldNotDelete(kept, of: ids.count, why: why) }
    }

    /// Some of the `count` calls the user deleted are still there. They are selected, and the window says why.
    public func couldNotDelete(_ kept: Set<UUID>, of count: Int, why: String) {
        selected = kept
        deleteProblem = .failure(title: count == 1 ? String(localized: "The call couldn't be deleted")
            : String(localized: "Not deleted: \(kept.count) of \(count) calls"), detail: why)
    }

    private func export(_ id: UUID) {
        if let call = library.call(id) { Self.export(call.markdown, as: call.fileName) }
    }

    private static func export(_ text: String, as name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                Usage.tell(.reportUsed, [.action: .name(UsageAction.export)])
            } catch {
                Usage.problem(.saving, .exportFailed)
                NSAlert(error: error).runModal()
            }
        }
    }

    /// With formatting for apps that take it, such as Gmail and Docs, and plain for the rest.
    private static func copy(_ call: SavedCall) { copy(call.plainText, html: call.html) }

    private static func copy(_ text: String, html: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(html, forType: .html)
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Problems and setup

    func fix(_ problem: Problem) {
        switch problem {
        case .screenRecordingPermission: openPrivacySettings("Privacy_ScreenCapture")
        case .microphonePermission: openPrivacySettings("Privacy_Microphone")
        default:
            if session.retryNotes() {  // With the AI that is picked now.
                callProvider = setup.provider
                tellHelpWanted()
            }
            Task { await checkAccount() }
        }
    }

    private func openPrivacySettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }

    var hebrewActions: HebrewSetupView.Actions {
        .init(download: { [self] in downloadHebrew() },
              cancelDownload: { [self] in
                  download?.cancel()
                  hebrew.download = .notStarted
                  Usage.tell(.hebrewDownload, [.step: .name(UsageStep.cancelled)])
              },
              checkWhisper: { [self] in hebrew.hasWhisper = HebrewModel.hasWhisper },
              close: { [self] in
                  if hebrew.download == .notStarted { Usage.tell(.hebrewOffer, [.step: .name(UsageStep.dismissed)]) }
                  defaults.set(true, forKey: Key.setupDone)
                  showsHebrewSetup = false
              })
    }

    /// Belongs to the app, not the sheet, so it carries on when the sheet closes.
    private func downloadHebrew() {
        hebrew.download = .running(0)
        let start = ContinuousClock.now
        Usage.tell(.hebrewDownload, [.step: .name(UsageStep.started)])
        let earlier = download
        download = Task {
            await earlier?.value  // One that was cancelled may still be writing to the same file.
            guard !Task.isCancelled else { return }
            do {
                try await HebrewModel.download { progress in
                    Task { @MainActor in if case .running = self.hebrew.download { self.hebrew.download = .running(progress) } }
                }
                hebrew.download = .done
                Usage.tell(.hebrewDownload, [.step: .name(UsageStep.finished), .minutes: .number(Int((ContinuousClock.now - start).components.seconds / 60) + 1)])
                await HebrewModel.warmUp()
            } catch {
                guard !Task.isCancelled else { return }
                hebrew.download = .failed(error.localizedDescription)
                Usage.tell(.hebrewDownload, [.step: .name(UsageStep.failed)])
                Usage.problem(.hebrewDownload, error, goesOn: false)
            }
        }
    }
}

extension Problem {
    /// The banners for a command say how to install or log in to it. The host's assistant has none of that.
    init(_ error: ClaudeError, from command: ClaudeCLI.Provider?) {
        self = switch error {
        case .notInstalled: .claudeNotInstalled
        case .notLoggedIn: .claudeNotLoggedIn
        case .usageLimit(let resets, let limit): .usageLimit(resets: resets, limit.map(PlanLimit.init) ?? .unknown(nil))
        case .unavailable(let reason): .transcriptOnly(reason)
        default: .notesFailed(error.localizedDescription)
        }
    }

    init(_ pause: AssistantPause) {
        self = if case .usageLimit(let resets, let limit) = pause.error {
            .usageLimit(resets: resets, limit.map(PlanLimit.init) ?? .unknown(nil))
        } else { .paused(why: pause.error.localizedDescription, onlyLookups: pause.isOnlyLookups) }
    }
}

extension PlanLimit {
    init(_ limit: UsageLimit) {
        self = switch limit.kind {
        case .fiveHour: .fiveHour
        case .weekly: .weekly
        case .model: .model(limit.model ?? "")
        case .spending: .spending
        case .other, .unknown: .unknown(limit.message)
        }
    }
}

extension LookupPlaces {
    init(_ kinds: Set<LookupKind>) { self.init(accounts: kinds.contains(.accounts), web: kinds.contains(.web)) }
}

extension LookedUp {
    init(_ lookup: Lookup, from command: ClaudeCLI.Provider?) {
        let state: State = switch lookup.state {
        case .looking: .looking
        case .found: .found
        case .nothing: .nothing
        // Its own time limit is short, so this says little about the connection.
        case .failed(.timedOut): .failed(String(localized: "That took too long."))
        case .failed(let error): .failed(error.message(for: command))
        }
        self.init(id: lookup.id, query: lookup.query, place: lookup.isAboutCall ? .call : lookup.kind == .web ? .web : lookup.kind == .files ? .files : .accounts, state: state,
                  facts: lookup.facts.map { .init(text: $0.text, source: $0.source) })
    }
}

extension SuggestedAnswer {
    init(_ answer: Answer, from command: ClaudeCLI.Provider?) {
        let state: State = switch answer.state {
        case .writing: ["", "-"].contains(answer.text) ? .thinking : .streaming
        case .done: .done
        case .failed(let error): .failed(error.message(for: command))
        }
        self.init(id: answer.id, question: answer.question, text: answer.text, state: state,
                  hints: answer.hints.map { Hint($0.text, isCovered: $0.isCovered) }, isSpent: answer.repliedAt != nil)
    }
}
