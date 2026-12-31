import AppKit
import AVFoundation
import BaruchCore
import BaruchNotes
import BaruchUI
import CoreGraphics
import Observation
import UniformTypeIdentifiers
import Synchronization

/// What the windows show: the call in progress, the saved ones, and everything set up before a call.
@MainActor @Observable
public final class AppModel {
    public let session: CallSession
    let library: CallLibrary
    /// A test run of the app: nothing is asked, listed or loaded by itself.
    package var isUnattended = false

    /// What the form before a call shows.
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
                account = setup.provider == .private ? .notNeeded : .checking
                session.startsPrivate = setup.provider == .private
                if setup.provider == .private, privateModel == nil { showsPrivateSetup = true }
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
            if let selection { library.saveAgain(selection) }
        }
    }
    /// Why what is selected is still there after the user deleted it.
    private(set) var deleteProblem: Problem?
    /// The user picked these in the list.
    func choose(_ calls: Set<UUID>) {
        if calls.count == 1, calls != selected, calls.first != ongoing?.id { Usage.tell(.pastCallOpened) }
        selected = calls
    }

    var search = "" {
        didSet { if query(oldValue).isEmpty, !query(search).isEmpty { Usage.tell(.searchUsed) } }
    }
    /// The calls the user is asked about, and the title of the first.
    var deleting: (ids: Set<UUID>, title: String)?
    var showsHebrewSetup = false {
        didSet { if showsHebrewSetup, !oldValue { Usage.tell(.hebrewOffer, [.step: .name(UsageStep.shown)]) } }
    }

    /// What comes at the start, one after the other and never over a call. The question about Hebrew is the last.
    enum Welcome: Identifiable {
        case intro, usage
        var id: Self { self }
    }
    var welcome: Welcome?
    /// Nothing of it is left. Only then is macOS made to ask for its permissions, so that its window isn't in the way.
    private(set) var isWelcomed = false
    /// Off in an app that shows Baruch, and in test runs.
    package var hasIntro = false
    /// Whether to share how Baruch is used. Nil in an app that shows Baruch.
    package var usageQuestion: UsageQuestion?
    /// Closed without an answer, it comes back at the next start.
    @ObservationIgnored private var askedAboutUsage = false

    /// The question which model writes the notes of private calls.
    var showsPrivateSetup = false
    /// What the user chose there. Nil until they were asked.
    private(set) var privateModel: PrivateModel?
    /// The file may have been deleted since, by another copy of Baruch.
    var gemma: HebrewSetup.Download { gemmaDownloaded == .done && !privateEngine.isDownloaded() ? .notStarted : gemmaDownloaded }
    private var gemmaDownloaded = HebrewSetup.Download.notStarted
    @ObservationIgnored private var gemmaDownload: Task<Void, Never>?
    /// Tests put a model of their own here.
    @ObservationIgnored var privateEngine: PrivateEngine

    /// What the user gave for the next call, or for the one going on.
    let shelf = FileShelf()

    private(set) var account = BaruchUI.ClaudeAccount.checking
    private(set) var permissionProblems: [Problem] = []
    private(set) var hebrew = HebrewSetup(hasWhisper: HebrewModel.hasWhisper)
    /// The app that seems to have the call, kept up to date by `watchApps`.
    private(set) var automaticApp: AutomaticApp?
    /// The user pressed Start before there was a call.
    public private(set) var isWaiting = false
    /// Apps that use sound but can't be recorded, so the list isn't read again for them every time.
    @ObservationIgnored private var unlisted: Set<String> = []
    /// Why the last call left nothing behind.
    private var notice: String?
    /// Whether any call so far had Hebrew in it, for users who have no Hebrew keyboard.
    private var heardHebrew: Bool
    @ObservationIgnored private var download: Task<Void, Never>?
    /// The user started the download that is running, unlike one that Baruch goes on with by itself.
    private var isDownloadByUser = false
    @ObservationIgnored private let hebrewEngine: HebrewEngine

    private enum Key {
        /// Set once the user started without the permission to record apps, so opening the window doesn't ask for it again.
        static let goesWithoutApps = "goesWithoutApps"
        static let app = "meetingApp", language = "language", userName = "userName", setupDone = "setupDone"
        /// Set once a call had Hebrew in it.
        static let heardHebrew = "heardHebrew", openedBefore = "openedBefore", sawIntro = "sawIntro"
        static let privateModel = "privateNotesModel"
        /// Set from the start of the download until it is done or the user stops it, so only one that Baruch's end or an error stopped goes on by itself.
        static let gemmaIsWanted = "privateNotesModelIsWanted"
        /// The same for the Hebrew model.
        static let hebrewIsWanted = "hebrewModelIsWanted"
    }
    /// Tests that change what is picked give their own, so others that run meanwhile don't get it.
    @ObservationIgnored private let defaults: UserDefaults

    /// `store` nil keeps calls in memory only.
    public convenience init(store: (any CallStore)?) {
        let unlocking = Unlocking(), missing = MissingModels()
        let library = CallLibrary(store: store) {
            let command = try Self.program(of: Self.picked)
            let stored = Self.storedModel(of: Self.picked)
            // Without a list the choice is taken at its word. If it isn't there, the first request says so.
            var cli = try await ClaudeCLI.find(provider: command, model: ModelLists.shared[command].map { command.model(for: stored, in: $0).model.id } ?? stored)
            cli.onMissingModel = { model in Task { @MainActor in missing.told?(command, model) } }
            cli.isUnlocked = { unlocking.isOn }
            return cli
        }
        self.init(session: CallSession(library: library), library: library, unlocking: unlocking)
        missing.told = { [weak self] in self?.isMissing($1, of: $0) }
    }

    init(session: CallSession, library: CallLibrary, unlocking: Unlocking = .init(), privateEngine: PrivateEngine = .init(), hebrewEngine: HebrewEngine = .init(), defaults: UserDefaults = HostSettings.defaults) {
        (self.unlocking, self.privateEngine, self.hebrewEngine, self.defaults) = (unlocking, privateEngine, hebrewEngine, defaults)
        privateModel = defaults.string(forKey: Key.privateModel).flatMap(PrivateModel.init)
        heardHebrew = defaults.bool(forKey: Key.heardHebrew)
        (self.session, self.library) = (session, library)
        // Whole before it is assigned: a later change would be saved as the user's choice, also when it came from a launch argument.
        var setup = CallSetup(language: defaults.string(forKey: Key.language).flatMap(LanguageSetting.init) ?? .automatic,
                          userName: defaults.string(forKey: Key.userName) ?? NSFullUserName())
        setup.provider = Self.picked(in: defaults)
        setup.model = defaults.string(forKey: Self.modelKey(setup.provider))
        (setup.looksThingsUp, setup.searchesWeb, setup.isProactive) = (session.looksThingsUp, session.searchesWeb, session.answersAutomatically)
        setup.translatesWithAssistant = session.translatesWithAssistant
        if setup.provider != .claude { defaults.removeObject(forKey: Self.unlockedKey) }  // As when another AI is picked.
        setup.isClaudeUnlocked = defaults.bool(forKey: Self.unlockedKey) && setup.provider == .claude
        unlocking.isOn = setup.isClaudeUnlocked
        self.setup = setup
        if setup.provider == .private { account = .notNeeded }
        session.startsPrivate = setup.provider == .private
        gemmaDownloaded = privateEngine.isDownloaded() ? .done : .notStarted
        if hebrewEngine.isDownloaded() { hebrew.download = .done }
        lookAtCalendar()
        library.privateNotes.findModel = { [weak self] in self?.modelForPrivateNotes }
        Usage.provider = setup.provider.usage
        shelf.onChange = { [weak session] in session?.files = $0 }
        session.onBegin = { [weak self] in self?.callBegan() }
        session.onEnd = { [weak self] in
            self?.callEnded()
            self?.lookForVoice()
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
    nonisolated private static var picked: AssistantProvider { picked(in: HostSettings.defaults) }
    nonisolated private static func picked(in defaults: UserDefaults) -> AssistantProvider {
        .picked(stored: defaults.string(forKey: "provider"), useCodex: defaults.bool(forKey: "useCodex"))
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
        guard let command, command.listsModels, let cli = try? await library.assistant(isPrivate: false) as? ClaudeCLI, cli.provider == command, let list = await cli.listModels() else { return }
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

    // MARK: Names from the calendar

    /// Whether the guests of the meeting that is on help to name the speakers. Off until the user wants it, and while macOS doesn't allow it.
    public private(set) var usesCalendar = false
    /// The user wants it, and macOS doesn't allow it.
    public private(set) var isCalendarDenied = false
    @ObservationIgnored var calendar = CalendarAccess.mac { didSet { lookAtCalendar() } }
    private static let calendarKey = "usesCalendarNames", calendarOfferedKey = "calendarNamesOffered"
    private var isCalendarOffered = false

    /// It may have changed in System Settings.
    public func lookAtCalendar() {
        let isWanted = defaults.bool(forKey: Self.calendarKey)
        isCalendarOffered = defaults.bool(forKey: Self.calendarOfferedKey)
        usesCalendar = isWanted && calendar.permission() == .given
        isCalendarDenied = isWanted && calendar.permission() == .denied
    }

    public func useCalendar(_ isWanted: Bool) async {
        endCalendarOffer()
        if isWanted, calendar.permission() == .notAsked { _ = await calendar.ask() }
        defaults.set(isWanted, forKey: Self.calendarKey)
        lookAtCalendar()
    }

    /// Once: when a call is about to begin, and not in the first one, when the user has enough to allow.
    package var offersCalendar: Bool {
        !isCalendarOffered && !isUnattended && !usesCalendar && session.state == .idle && setup.provider != .private && appOnCall != nil && !library.calls.isEmpty
            && calendar.permission() == .notAsked
    }

    package func answerCalendarOffer(_ isWanted: Bool) async {
        if isWanted { await useCalendar(true) } else { endCalendarOffer() }
    }

    private func endCalendarOffer() {
        isCalendarOffered = true
        defaults.set(true, forKey: Self.calendarOfferedKey)
    }

    /// Who may be in the call that just began. It doesn't wait for this.
    private func lookForGuests() {
        guard usesCalendar, !isUnattended, !session.isPrivate, let id = session.callID else { return }
        let app = session.microphoneOnly == nil ? session.appID : nil, userName = session.userName, calendar = calendar
        Task {
            let now = Date(), events = await calendar.events(now)
            guard session.callID == id, !session.isPrivate else { return }
            session.guests = CalendarGuests.names(in: events, at: now, app: app, userName: userName)
        }
    }

    /// The command in use. Nil with Private.
    private var command: ClaudeCLI.Provider? { setup.provider.command }
    /// Of the call going on, for what went wrong in it.
    private var callCommand: ClaudeCLI.Provider { (session.isPrivate ? nil : callProvider.command) ?? command ?? .claude }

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
        await library.load()
        welcomeNext()
        if privateModel == .gemma, gemma != .done, defaults.bool(forKey: Key.gemmaIsWanted), gemmaProblem == nil { downloadGemma() }  // It goes on where it stopped.
        isLoaded = true
        tellOpened()
    }

    /// The next thing to show at the start. Also when one was closed.
    func welcomeNext() {
        guard welcome == nil else { return }
        let isFree = session.state == .idle && !isWaiting
        if !isWelcomed, isFree, canShowIntro, isNew, !defaults.bool(forKey: Key.sawIntro) { return showIntro() }
        if !isWelcomed, isFree, !askedAboutUsage, let usageQuestion, usageQuestion.isOpen() {
            askedAboutUsage = true
            return welcome = .usage
        }
        isWelcomed = true
        guard isFree else { return }
        // Whoever isn't asked isn't marked as asked either, so a Hebrew keyboard added later brings the question.
        showsHebrewSetup = !defaults.bool(forKey: Key.setupDone) && HebrewUse.isLikely
    }

    private var isNew: Bool { library.calls.isEmpty && !defaults.bool(forKey: Key.openedBefore) && !defaults.bool(forKey: Key.setupDone) }

    package var canShowIntro: Bool { hasIntro && welcome == nil && !showsHebrewSetup && !showsPrivateSetup && deleting == nil && !isLive }
    package func showIntro() {
        guard canShowIntro else { return }
        defaults.set(true, forKey: Key.sawIntro)
        welcome = .intro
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
        // Until then nothing of this was kept, and the first time is still to be told.
        if usageQuestion?.isOpen() != true { defaults.set(true, forKey: Key.openedBefore) }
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
        library.privateNotes.go()  // Apple's model may be there now.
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
    func checkAccount() async {
        let provider = setup.provider
        guard provider != .private else { return account = .notNeeded }
        let result: BaruchUI.ClaudeAccount
        do {
            let found = try await library.assistant(isPrivate: false).account()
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
        if account == .notInstalled { problems.append(.claudeNotInstalled) }
        if account == .notLoggedIn { problems.append(.claudeNotLoggedIn) }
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
        }, automaticApp: automaticApp, account: account, problems: problems, hebrewModelReady: hebrew.hasWhisper && hebrew.download == .done, heardHebrew: heardHebrew, isStarting: session.state == .preparing, isWaiting: isWaiting)
        if !isLive { (form.files, form.typedFiles) = (shelf.shown, shelf.typed) }  // Then they are those of the call.
        return form
    }

    /// Whether anything goes on that would be lost if Baruch ended now: a call or the wait for one, notes being written, or the
    /// Hebrew model on its way because the user just asked for it. What Baruch does about that by itself can go on for long and must not hold up an update.
    public var isBusy: Bool {
        var isDownloading = false
        if case .running = hebrew.download { isDownloading = isDownloadByUser }
        return session.state != .idle || isWaiting || !library.writing.isEmpty || isDownloading
    }

    /// A call whose last save failed is only in memory. Not part of `isBusy`: it may stay so for long, and what the user asks for goes on.
    package var hasUnsaved: Bool { library.hasUnsaved }

    /// Tries it once more. Why it still isn't saved, or nil if everything is.
    package func saveAll() -> String? {
        session.save()
        library.saveAgain()
        return library.hasUnsaved ? library.problem ?? "" : nil
    }

    /// Whether something was typed or added for the next call. It isn't saved anywhere.
    package var hasDraft: Bool { !setup.background.isEmpty || !shelf.shown.isEmpty }

    /// Asked of macOS now, unlike `appOnCall`, which is only kept up to date while something shows it.
    package static func isAnyAppUsingMicrophone() async -> Bool { await MeetingAppFinder.current().values.contains { $0.microphone } }

    /// Ends the call, or the wait for one. Returns when the final notes are written or failed. A call that is still getting
    /// ready is given up without a trace, which can take a few seconds.
    public func stop() async {
        isWaiting = false
        await session.stop()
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
        if offersCalendar { endCalendarOffer() }  // It was there to see.
        shelf.check(setup.background)
        session.startsPrivate = setup.provider == .private
        session.appID = appID
        session.usesOnlyMicrophone = setup.microphoneOnly
        session.languageChoice = LanguageChoice(rawValue: setup.language.rawValue) ?? .automatic
        session.userName = setup.userName.trimmingCharacters(in: .whitespacesAndNewlines)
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
        setup.background = ""
    }

    /// As Start with this app picked.
    package func start(in appID: String) async {
        guard session.state == .idle else { return }
        isWaiting = false
        let picked = (setup.appID, setup.microphoneOnly)
        (setup.appID, setup.microphoneOnly) = (appID, false)
        await pressStart()
        if setup.appID == appID { (setup.appID, setup.microphoneOnly) = picked }  // It didn't start.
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
        // Without Proactive mode nothing goes by itself, so nothing is paused either.
        let pause = session.state == .listening && session.answersAutomatically ? session.notes?.pause : nil
        if let pause { problems.append(Problem(pause, from: callCommand)) }
        if pause?.isOnlyLookups != false, let error = session.notesError { problems.append(Problem(error, from: callCommand)) }
        if let problem = library.problem { problems.append(.other(problem)) }
        let notes = session.notes
        var call = LiveCall(
            title: title, language: LanguageSetting(rawValue: session.languageChoice.rawValue) ?? .automatic,
            detectedLanguage: SpokenLanguage(rawValue: session.language.rawValue), status: status, clock: clock,
            answers: notes?.answers.map { SuggestedAnswer($0, from: callCommand) } ?? [], currentAnswerID: notes?.currentAnswerID, answersAutomatically: session.answersAutomatically,
            notes: notes.map { .init(followUps: $0.notes.followUps, summary: $0.notes.summary, decisions: $0.notes.decisions) } ?? .init(),
            notesUpdatedAt: session.notesUpdatedAt, isUpdatingNotes: notes?.isUpdatingNotes ?? false, hasClaude: notes != nil,
            transcript: session.transcript,
            problems: problems, microphoneOnly: session.microphoneOnly, knowsUserVoice: session.knowsUserVoice, endsAt: session.endsAt,
            catchingUp: CatchingUp(sound: session.backlog.sound, timeLeft: session.backlog.timeLeft, isOver: session.state == .stopping))
        call.drafts = [Speaker.them, .me].compactMap { speaker in
            session.drafts[speaker].map { shown in
                // With only the microphone nobody is known before their voice is, as for a new line.
                let isRoom = session.microphoneOnly != nil
                return LiveDraftText(side: speaker == .me && !isRoom ? .me : .them, speaker: isRoom ? BaruchNotes.TranscriptLine.someone : nil,
                                     time: shown.began, text: shown.draft.text)
            }
        }
        call.lookups = notes?.lookups.shown.map { LookedUp($0, from: callCommand) } ?? []
        // Of the assistant this call began with, whatever is picked for the next.
        call.lookupPlaces = notes.map { LookupPlaces($0.lookups.possible) } ?? .init()
        call.files = session.isPrivate ? [] : shelf.shown
        call.privacy = !session.isPrivate ? .none : session.wasShared ? .since(callProvider.label) : .whole
        call.translation = LiveTranslation(
            language: session.translator.into.flatMap { LanguageSetting(rawValue: $0.rawValue) }, isShown: session.showsTranslation,
            choices: session.languageChoice == .automatic ? [.hebrew, .english] : [],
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
        actions.files = session.isPrivate ? nil : fileActions
        if !session.isPrivate { actions.makePrivate = { [self] in makePrivate() } }
        actions.renameSpeaker = { [self] was, name in if let id = session.callID { renameSpeaker(was, to: name, in: id) } }
        actions.setSearchesWeb = { [self] in setForThisCall(\.searchesWeb, $0) }
        actions.translate = { [self] in session.translate(to: $0.flatMap { CallLanguage(rawValue: $0.rawValue) }) }
        actions.translationDownloaded = { [self] in session.translator.downloaded() }
        return actions
    }

    private func callBegan() {
        welcome = nil  // It can begin from the menu bar.
        callProvider = setup.provider
        Usage.provider = setup.provider.usage
        isCallTold = true
        lookForGuests()
    }

    /// Turns the call going on private. There is no way back.
    private func makePrivate() {
        guard isLive, !session.isPrivate else { return }
        session.makePrivate()
        if privateModel == nil { showsPrivateSetup = true }
    }

    /// Of the call going on, whatever is picked for the next.
    private var callProvider = AssistantProvider.claude

    // MARK: Naming a speaker

    /// Everyone shown as `was` in a call.
    func renameSpeaker(_ was: String, to name: String, in id: UUID) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name != was, !BaruchUI.TranscriptLine.isReserved(name) else { return }
        if id == session.callID { session.renameSpeaker(was, to: name) }
        if id != ongoing?.id { library.renameSpeaker(id, was, to: name) }
    }

    /// What went wrong with the sound of the call.
    private var sessionProblem: Problem? {
        session.error.map { session.stoppedEarly ? .failure(title: String(localized: "Listening stopped"), detail: $0) : .other($0) }
    }

    var fileActions: FileActions { FileActions(add: { [self] in shelf.add($0) }, remove: { [self] in shelf.remove($0) }) }

    /// Only for what the user writes in the field: a path in it stands for the file.
    func typeBackground(_ text: String) {
        shelf.userTyped(text, over: setup.background, isDuringCall: isLive)
        setup.background = text
    }

    private func callEnded() {
        shelf.clear(notes: setup.background)
        for (path, value) in usual { session[keyPath: path] = value }
        usual = [:]
        // A line or two may be English that was misheard.
        if !heardHebrew, session.lines.count(where: { $0.isFinal && $0.language == .hebrew }) > 2 {
            heardHebrew = true
            defaults.set(true, forKey: Key.heardHebrew)
        }
        tellCallEnded(session.ending)
        guard library.call(session.callID) == nil else { return }
        notice = [session.error, String(localized: "Nothing was said, so there is nothing to keep from this call.")].compactMap { $0 }.joined(separator: " ")
        if selection == session.callID { selection = nil }
    }

    /// Saves the call, and those that couldn't be saved before. Baruch may end right after, so the call counts as ended now. Can be called more than once.
    public func willQuit() {
        _ = saveAll()
        session.stopWaitingPrograms()
        gemmaDownload?.cancel()
        library.privateNotes.stop()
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
        let liveID = isLive ? session.callID : nil, hasNoNotesModel = privateModel == .apple && modelForPrivateNotes == nil
        return library.calls.compactMap { call in
            guard call.id != liveID, let found = query.isEmpty ? "" : call.match(query) else { return nil }
            return PastCall(id: call.id, title: call.title, appName: call.appName, date: call.began, duration: call.duration,
                            snippet: found.isEmpty ? nil : found,
                            status: library.writing.contains(call.id) ? String(localized: "Writing the notes…") : library.privateNotes.isWaiting(call) ? (hasNoNotesModel ? String(localized: "Only the transcript") : String(localized: "Private notes are still to come")) : call.final == nil ? String(localized: "Final notes not written") : nil)
        }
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
        if let deleteProblem, id == selection { report?.problem = deleteProblem }
        return report
    }

    private func savedReport(_ id: UUID) -> CallReport? {
        guard let call = library.call(id) else { return nil }
        // Of the lines as they were said: joined, a few single words would look like more than they are.
        let hasTranslation = call.transcript.contains { $0.translation != nil && BaruchUI.TranscriptLine.isSurelyAnotherLanguage($0.text) }
        let state: CallReport.State = if library.writing.contains(id) { .writing }
            else if call.final != nil { .ready }
            else if let failure = library.failures[id] { .failed(call.isPrivate == true || failure == Self.needsAnAI ? .notesFailed(failure.words) : Problem(failure, from: command ?? .claude)) }
            else if library.privateNotes.isWaiting(call) { .waiting(whyPrivateNotesWait) }
            else if call.isPrivate == true, library.privateNotes.hasGivenUp(call) { .failed(.notesFailed(String(localized: "The model on this Mac failed several times."))) }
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
        report.isUnsaved = library.isUnsaved(id)
        report.isPrivate = call.isPrivate == true
        report.isByApple = call.isByApple
        return report
    }

    func reportActions(_ id: UUID) -> CallReportActions {
        var actions = CallReportActions(
            copy: { [self] in used(.copy); library.call(id).map(Self.copy) },
            email: { [self] in used(.email); if let url = library.call(id)?.email { NSWorkspace.shared.open(url) } },
            shared: { [self] in library.call(id)?.signedText ?? "" },
            exportMarkdown: { [self] in export(id) },
            retry: { [self] in
                used(.retry)
                if !isLive { Usage.provider = library.call(id)?.isPrivate == true ? AssistantProvider.private.usage : setup.provider.usage }
                if library.call(id)?.isPrivate == true { return library.privateNotes.retry(id) }
                Task { await library.writeNotes(for: id) } },
            delete: { [self] in askToDelete([id]) },
            rename: { [self] in library.rename(id, to: $0) },
            fix: { [self] in fix($0) })
        actions.choosePrivateModel = { [self] in showsPrivateSetup = true }
        actions.renameSpeaker = { [self] in renameSpeaker($0, to: $1, in: id) }
        return actions
    }

    private func used(_ action: UsageAction) { Usage.tell(.reportUsed, [.action: .name(action)]) }

    /// Never the call in progress.
    func askToDelete(_ ids: Set<UUID>) {
        let ids = ids.filter { $0 != ongoing?.id && library.call($0) != nil }
        if let first = library.call(ids.first) { deleting = (ids, first.title) }
    }

    /// What deleting so many calls does, for the question.
    func consequence(of count: Int) -> String {
        count > 1 ? String(localized: "Their transcripts and notes go to the Trash. To get them back, choose Put Back there.")
            : String(localized: "Its transcript and notes go to the Trash. To get them back, choose Put Back there.")
    }

    func delete(_ ids: Set<UUID>) {
        used(.delete)
        let before = pastCalls.map(\.id)
        let (kept, why) = library.delete(ids)
        letGo(of: ids.subtracting(kept), from: before)
        if let why { couldNotDelete(kept, of: ids.count, why: why) }
    }

    /// Some of the `count` calls the user deleted are still there. They are selected, and the window says why.
    private func couldNotDelete(_ kept: Set<UUID>, of count: Int, why: String) {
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
    private static func copy(_ call: SavedCall) { copy(call.signedText, html: call.signedHTML) }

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
            if session.retryNotes() { callProvider = setup.provider }  // With the AI that is picked now.
            Task { await checkAccount() }
        }
    }

    private func openPrivacySettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }

    var hebrewActions: HebrewSetupView.Actions {
        .init(download: { [self] in downloadHebrew(byUser: true) },
              cancelDownload: { [self] in
                  download?.cancel()
                  (hebrew.download, hebrew.triesAgain) = (.notStarted, false)
                  defaults.removeObject(forKey: Key.hebrewIsWanted)
                  Usage.tell(.hebrewDownload, [.step: .name(UsageStep.cancelled)])
              },
              checkWhisper: { [self] in hebrew.hasWhisper = HebrewModel.hasWhisper },
              close: { [self] in
                  if hebrew.download == .notStarted { Usage.tell(.hebrewOffer, [.step: .name(UsageStep.dismissed)]) }
                  defaults.set(true, forKey: Key.setupDone)
                  showsHebrewSetup = false
              })
    }

    /// When Baruch starts, also with no window: a download that its end or an error stopped goes on where it was.
    package func goOnWithHebrew() {
        if defaults.bool(forKey: Key.hebrewIsWanted), hebrew.download == .notStarted { downloadHebrew(byUser: false) }
    }

    /// Belongs to the app, not the sheet, so it carries on when the sheet closes. What Baruch does by itself tells only that it is done, and
    /// what waiting doesn't help: a Mac that is offline all day would tell of every try.
    private func downloadHebrew(byUser: Bool) {
        (hebrew.download, hebrew.triesAgain, isDownloadByUser) = (.running(0), false, byUser)
        defaults.set(true, forKey: Key.hebrewIsWanted)
        let start = ContinuousClock.now
        if byUser { Usage.tell(.hebrewDownload, [.step: .name(UsageStep.started)]) }
        let earlier = download
        earlier?.cancel()  // It may be waiting for its next try.
        download = Task {
            await earlier?.value  // One that was cancelled may still be writing to the same file.
            guard !Task.isCancelled else { return }
            do {
                try await hebrewEngine.download { progress in
                    Task { @MainActor in if case .running = self.hebrew.download { self.hebrew.download = .running(progress) } }
                }
                hebrew.download = .done
                defaults.removeObject(forKey: Key.hebrewIsWanted)
                var values: [UsageEvent.Key: UsageValue] = [.step: .name(UsageStep.finished)]
                if byUser { values[.minutes] = .number(Int((ContinuousClock.now - start).components.seconds / 60) + 1) }  // Else nobody knows how long it took in all.
                Usage.tell(.hebrewDownload, values)
                await hebrewEngine.warmUp()
            } catch {
                guard !Task.isCancelled else { return }
                let mayPass = HebrewModel.mayPass(error)
                (hebrew.download, hebrew.triesAgain) = (.failed(error.localizedDescription), mayPass)
                if byUser, !mayPass { Usage.tell(.hebrewDownload, [.step: .name(UsageStep.failed)]) }
                if byUser || !mayPass { Usage.problem(.hebrewDownload, error, goesOn: mayPass) }
                if mayPass { await tryHebrewLater() }
            }
        }
    }

    /// Not during a call, which needs the Mac and the connection for itself.
    private func tryHebrewLater() async {
        repeat {
            try? await Task.sleep(for: hebrewEngine.patience)
            guard !Task.isCancelled else { return }
        } while session.state != .idle
        downloadHebrew(byUser: false)
    }

    // MARK: The model for private notes

    /// Private is no AI, so with it picked there is none for the other calls either.
    nonisolated static func program(of provider: AssistantProvider) throws -> ClaudeCLI.Provider {
        guard let command = provider.command else { throw needsAnAI }
        return command
    }

    func choosePrivateModel(_ model: PrivateModel) {
        guard model != privateModel else { return }
        privateModel = model
        defaults.set(model.rawValue, forKey: Key.privateModel)
        library.privateNotes.modelChanged()
    }

    /// Goes on when the sheet closes, and at the next start if Baruch quits before it is done.
    func downloadGemma() {
        guard gemma != .done else { return }
        if case .running = gemma { return }
        gemmaDownloaded = .running(0)
        defaults.set(true, forKey: Key.gemmaIsWanted)
        let earlier = gemmaDownload
        gemmaDownload = Task {
            await earlier?.value  // One that was cancelled may still be writing to the same file.
            guard !Task.isCancelled else { return }
            do {
                try await privateEngine.download { progress in
                    Task { @MainActor in if case .running = self.gemma { self.gemmaDownloaded = .running(progress) } }
                }
                guard !Task.isCancelled else { return }
                gemmaDownloaded = .done
                defaults.removeObject(forKey: Key.gemmaIsWanted)
                library.privateNotes.go()
            } catch {
                guard !Task.isCancelled else { return }
                gemmaDownloaded = .failed(error.localizedDescription)
            }
        }
    }

    /// What is there stays, for when the user wants it after all.
    func cancelGemma() {
        gemmaDownload?.cancel()
        gemmaDownloaded = .notStarted
        defaults.removeObject(forKey: Key.gemmaIsWanted)
    }

    /// The user doesn't want it any more, so from now on it is as if they had declined it.
    func deleteGemma() {
        cancelGemma()
        choosePrivateModel(.apple)
        let earlier = gemmaDownload
        gemmaDownload = Task {
            await earlier?.value
            do { try privateEngine.delete() } catch { gemmaDownloaded = .failed(error.localizedDescription) }
        }
    }
}

extension AssistantProvider {
    /// Nil for Private, which is no AI. Whoever needs one has to say what happens then.
    var command: ClaudeCLI.Provider? {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .agy: .agy
        case .copilot: .copilot
        case .private: nil
        }
    }
}

extension Problem {
    /// The banners say how to install or log in to the command.
    init(_ error: ClaudeError, from command: ClaudeCLI.Provider) {
        self = switch error {
        case .notInstalled: .claudeNotInstalled
        case .notLoggedIn: .claudeNotLoggedIn
        case .usageLimit(let resets, let limit): .usageLimit(resets: resets, limit.map(PlanLimit.init) ?? .unknown(nil))
        case .unavailable(let reason): .transcriptOnly(reason)
        default: .notesFailed(error.localizedDescription)
        }
    }

    init(_ pause: AssistantPause, from command: ClaudeCLI.Provider) {
        self = if case .usageLimit(let resets, let limit) = pause.error {
            .usageLimit(resets: resets, limit.map(PlanLimit.init) ?? .unknown(nil))
        } else { .paused(why: pause.error.message(for: command), onlyLookups: pause.isOnlyLookups) }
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
    init(_ lookup: Lookup, from command: ClaudeCLI.Provider) {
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
    init(_ answer: Answer, from command: ClaudeCLI.Provider) {
        let state: State = switch answer.state {
        case .writing: ["", "-"].contains(answer.text) ? .thinking : .streaming
        case .done: .done
        case .failed(let error): .failed(error.message(for: command))
        }
        self.init(id: answer.id, question: answer.question, text: answer.text, state: state,
                  hints: answer.hints.map { Hint($0.text, isCovered: $0.isCovered) }, isSpent: answer.repliedAt != nil)
    }
}
