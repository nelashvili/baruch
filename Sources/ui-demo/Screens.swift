import BaruchUI
import SwiftUI

struct Screen: Identifiable {
    let name: String
    var size: CGSize?
    var windowChrome = false
    /// Drawn as Baruch's strip next to a video call.
    var meeting: MeetingScene.Moment?
    let view: AnyView
    var id: String { name }

    @MainActor init(_ name: String, _ width: CGFloat? = nil, _ height: CGFloat? = nil, chrome: Bool = false, @ViewBuilder _ view: @MainActor () -> some View) {
        self.name = name
        if let width, let height { size = CGSize(width: width, height: height) }
        windowChrome = chrome
        self.view = AnyView(view())
    }

    @MainActor init(_ name: String, besideMeeting moment: MeetingScene.Moment, @ViewBuilder _ view: @MainActor () -> some View) {
        self.init(name, MeetingScene.strip.width, MeetingScene.strip.height, chrome: true, view)
        meeting = moment
    }
}

@MainActor enum Screens {
    private static func settings(_ setup: CallSetup, models: ModelOptions = Samples.models) -> some View {
        // As in the app, or the first row isn't there. Only once it is on screen, because it hides every window of the demo.
        SettingsView(setup: .constant(setup), models: models).onAppear { ScreenPrivacy.shared.start() }
    }
    private static func edited(_ setup: CallSetup, _ edit: (inout CallSetup) -> Void) -> CallSetup {
        var setup = setup
        edit(&setup)
        return setup
    }

    static let all: [Screen] = ReadmeShots.screens + [
        // 1. Before a call
        Screen("1-before-call-ready", 620, 720) { pre(PreCall(apps: Samples.apps, account: Samples.account), CallSetup(appID: "chrome", userName: "Dana")) },
        Screen("1-before-call-detected", 620, 780) { pre(PreCall(apps: Samples.apps, automaticApp: .init(id: "chrome", reason: .microphone), account: Samples.account), CallSetup( userName: "Dana", background: Samples.backgroundEnglish)) },
        Screen("1-before-call-notices", 620, 780) { notices() },
        Screen("1-before-call-notices-narrow", 340, 780) { notices() },
        Screen("1-before-call-hebrew", 620, 740) { pre(PreCall(apps: Samples.apps, account: Samples.account, hebrewModelReady: false), CallSetup(appID: "chrome", language: .hebrew, userName: "דנה", background: Samples.backgroundHebrew)) },
        Screen("1-before-call-language-set", 620, 720) { pre(PreCall(apps: Samples.apps, account: Samples.account), CallSetup(appID: "chrome", language: .hebrew, userName: "Dana")) },
        Screen("1-before-call-quiet", 620, 740) { pre(PreCall(apps: Samples.apps, account: Samples.account), edited(CallSetup(appID: "chrome", userName: "Dana")) { $0.isProactive = false }) },
        Screen("1-before-call-waiting", 360, 720) { pre(PreCall(apps: Samples.apps, account: Samples.account, isWaiting: true), CallSetup(userName: "Dana")) },
        Screen("1-settings") { settings(CallSetup()) },
        Screen("1-settings-no-guardrails") { settings(edited(CallSetup()) { $0.isClaudeUnlocked = true }) },
        Screen("1-settings-lookups-off") { settings(edited(CallSetup()) { $0.looksThingsUp = false }) },
        Screen("1-settings-quiet") { settings(edited(CallSetup()) { $0.isProactive = false }) },
        Screen("1-settings-small-screen", 440, 500) { SettingsPage(most: 500) { settings(CallSetup()) } },
        Screen("1-settings-whole") {
            SettingsPage(most: 2000) {
                settings(CallSetup())
                MeetingSettingsView(isOn: .constant(true), permission: .denied) {}
                UpdateSettingsView(version: "0.4", state: .upToDate, isAutomatic: .constant(true), canRestart: true, check: {}, restart: {})
                UsageSettingsView(isOn: .constant(true), details: URL(string: "https://example.com")!)
                DataSettingsView(hasVoice: true, canUninstall: true, forgetVoice: {}, uninstall: {})
            }
        },
        Screen("1-before-call-private-agents", 620, 740) { pre(PreCall(apps: Samples.apps, account: Samples.account), edited(CallSetup(appID: "chrome", userName: "Dana")) { $0.provider = .private }).environment(\.agentsReadPrivateCalls, true) },
        Screen("1-settings-agents") {
            AgentsSettingsView(agents: [.init(id: .claude, state: .connected), .init(id: .codex, state: .off), .init(id: .agy, state: .elsewhere), .init(id: .copilot, state: .failed("it didn't answer."))],
                               readsPrivateCalls: .constant(false), settingsForOthers: "", details: URL(string: "https://example.com")!, connect: { _ in }, disconnect: { _ in })
        },
        Screen("1-settings-data") {
            VStack(spacing: 0) {
                settings(CallSetup())
                DataSettingsView(hasVoice: true, canUninstall: true, isOpen: true, forgetVoice: {}, uninstall: {})
            }
        },
        Screen("1-settings-update") {
            VStack(spacing: 0) {
                settings(CallSetup())
                UpdateSettingsView(version: "0.4", state: .ready("0.5"), isAutomatic: .constant(true), canRestart: true, check: {}, restart: {})
            }
        },
        Screen("1-settings-codex") { settings(edited(CallSetup()) { $0.provider = .codex }, models: Samples.codexModels) },
        Screen("1-settings-model-gone") { settings(CallSetup(), models: ModelOptions(choices: Samples.models.choices, used: "sonnet", gone: "Opus 5.6")) },
        Screen("1-before-call-last-used", 340, 720) { pre(PreCall(apps: Samples.apps, automaticApp: .init(id: "chrome", reason: .lastTime), account: Samples.account), CallSetup(userName: "Dana")) },
        Screen("1-before-call-found-narrow", 340, 720) { pre(PreCall(apps: Samples.apps, automaticApp: .init(id: "chrome", reason: .microphone), account: Samples.account), CallSetup(userName: "Dana")) },
        Screen("1-before-call-long-name", 340, 720) { pre(PreCall(apps: [.init(id: "teams", name: "Microsoft Teams (work or school)", icon: nil)], automaticApp: .init(id: "teams", reason: .microphone), account: Samples.account), CallSetup(userName: "Dana")) },
        Screen("1-before-call-app-closed", 620, 720) { pre(PreCall(apps: Samples.apps, account: Samples.account), CallSetup(appID: "gone", userName: "Dana")) },
        Screen("1-before-call-starting", 620, 720) { pre(PreCall(apps: Samples.apps, account: Samples.account, isStarting: true), CallSetup(appID: "chrome", userName: "Dana")) },

        Screen("1-before-call-microphone", 620, 720) { pre(PreCall(apps: Samples.apps, automaticApp: .init(id: "chrome", reason: .microphone), account: Samples.account, problems: [.screenRecordingPermission]), CallSetup(microphoneOnly: true, userName: "Dana")) },

        // Private
        Screen("1-before-call-private", 620, 720) { pre(PreCall(apps: Samples.apps, account: .notNeeded), edited(CallSetup(appID: "chrome", userName: "Dana")) { $0.provider = .private; $0.isProactive = false }) },
        live("2-live-private", Samples.kept(.whole), tab: .transcript),
        live("2-live-private-since", Samples.kept(.since("Claude Code")), tab: .transcript, width: 320),
        Screen("3-after-call-private", 760, 780) { report(Samples.edited(Samples.report) { $0.isPrivate = true }) },
        Screen("3-after-call-private-apple", 760, 780) { report(Samples.edited(Samples.report) { $0.isPrivate = true; $0.isByApple = true }) },
        Screen("3-after-call-private-waiting", 760, 420) { report(Samples.edited(Samples.report) { $0.isPrivate = true; $0.state = .waiting(.init(text: "This Mac writes the notes when the model is downloaded.", needsModel: true)) }) },
        privately("5-private-setup", PrivateSetup()),
        privately("5-private-setup-downloading", PrivateSetup(choice: .gemma, download: .running(0.42))),
        privately("5-private-setup-failed", PrivateSetup(choice: .gemma, download: .failed("This Mac's disk is too full for the model. Free up 2.1 GB, then try again."), appleProblem: "Apple Intelligence is off. You can turn it on in System Settings.")),
        privately("5-private-setup-small-mac", PrivateSetup(canDownload: false, gemmaProblem: "Gemma 4 needs a Mac with at least 16 GB of memory, and this one has 8 GB.")),
        privately("5-private-setup-done", PrivateSetup(choice: .gemma, download: .done, sizeOnDisk: 4_590_807_392)),
        Screen("1-settings-private") {
            VStack(spacing: 0) {
                settings(edited(CallSetup()) { $0.provider = .private }, models: ModelOptions())
                PrivateSettingsView(PrivateSetup(choice: .gemma, download: .done, sizeOnDisk: 4_590_807_392), actions: privateActions)
                PrivateSettingsView(PrivateSetup(choice: .gemma, download: .running(0.42), sizeOnDisk: 1_900_000_000), actions: privateActions)
                PrivateSettingsView(PrivateSetup(choice: .apple), actions: privateActions)
                PrivateSettingsView(PrivateSetup(choice: .apple, download: .done, sizeOnDisk: 4_590_807_392), actions: privateActions)
                PrivateSettingsView(PrivateSetup(choice: .apple, canDownload: false, gemmaProblem: "Gemma 4 needs a Mac with at least 16 GB of memory, and this one has 8 GB."), actions: privateActions)
            }
        },
        menu("6-menu-private-detected", call: nil, detected: Samples.apps[0], isPrivate: true),
        menu("6-menu-private", call: Samples.kept(.whole)),

        // 2. During a call
        live("2-live-answer", Samples.live(sharing: "s1")),
        live("2-live-waiting", Samples.live(answers: [], notes: LiveNotes())),
        live("2-live-thinking", Samples.live(answers: [Samples.earlierAnswer, SuggestedAnswer(question: Samples.question)])),
        live("2-live-streaming", Samples.live(answers: [Samples.earlierAnswer, SuggestedAnswer(question: Samples.question, text: String(Samples.answer.prefix(74)), state: .streaming)])),
        live("2-live-not-sure", Samples.live(answers: [SuggestedAnswer(question: "What did the security review say about storing cards?", text: "The security review hasn't come up on this call or in your notes. You could offer to check and reply today.", state: .notSure)])),
        live("2-live-long-answer", Samples.live(answers: [SuggestedAnswer(question: Samples.question, text: Samples.answer + " If you want a safer number to plan with, I would use half of the gain until we see the side by side results.", state: .done)])),
        live("2-live-paused", Samples.live(status: .paused)),
        live("2-live-transcript", Samples.live(), tab: .transcript),
        live("2-live-hebrew", Samples.live(.hebrew)),
        live("2-live-hebrew-streaming", Samples.live(.hebrew, answers: [SuggestedAnswer(question: Samples.questionHebrew, text: String(Samples.answerHebrew.prefix(60)), state: .streaming)])),
        live("2-live-hebrew-transcript", Samples.live(.hebrew), tab: .transcript),
        live("2-live-hebrew-draft", Samples.drafting([.them]), tab: .transcript),
        live("2-live-hebrew-drafts", Samples.drafting([.them, .me]), tab: .transcript, width: 320),

        // Read in another language than the one spoken
        live("2-translation-to-hebrew", Samples.translated(to: .hebrew), tab: .translation),
        live("2-translation-to-hebrew-summary", Samples.translated(to: .hebrew)),
        live("2-translation-to-english", Samples.translated(to: .english), tab: .translation),
        live("2-translation-to-hebrew-narrow", Samples.translated(to: .hebrew), tab: .translation, width: 320),
        live("2-translation-to-english-narrow", Samples.translated(to: .english), tab: .translation, width: 320),
        live("2-translation-short", Samples.translated(to: .hebrew), tab: .translation, width: 340, height: 480),
        live("2-translation-lines-only", Samples.edited(Samples.translated(to: .hebrew)) { $0.answers = []; $0.notes.followUps = [] }, tab: .translation),
        live("2-translation-offered", Samples.edited(Samples.live()) { $0.translation.choices = [.english, .hebrew] }, tab: .transcript, width: 320),
        live("2-translation-download", Samples.edited(Samples.translated(to: .hebrew, state: .needsDownload(from: "en", to: "he"))) { $0.answers = [] }, tab: .translation, width: 340),

        live("2-live-detecting-language", Samples.live(answers: [], notes: LiveNotes(), detecting: true, transcript: [])),
        live("2-live-language-corrected", Samples.live(.hebrew, setting: .hebrew)),
        live("2-live-mixed-transcript", Samples.live(transcript: Samples.transcriptMixed), tab: .transcript),

        live("2-live-answers-off", Samples.edited(Samples.live()) { $0.answersAutomatically = false }),
        live("2-live-quiet", Samples.edited(Samples.live(answers: [], notes: LiveNotes())) { $0.answersAutomatically = false; $0.lookupPlaces = .init(accounts: true, web: true) }),
        live("2-live-updating", Samples.edited(Samples.live()) { $0.isUpdatingNotes = true }),
        live("2-live-no-sound", Samples.live(answers: [], notes: LiveNotes(), problems: [.noSound("Google Chrome")], transcript: [])),
        live("2-live-microphone", Samples.room(.chosen)),
        live("2-live-microphone-transcript", Samples.room(.chosen), tab: .transcript),
        live("2-live-microphone-no-permission", Samples.edited(Samples.room(.noPermission)) { $0.knowsUserVoice = false; $0.answers = [] }),
        live("2-live-microphone-gone", Samples.edited(Samples.room(.chosen)) { $0.problems = [.noMicrophone] }),
        Screen("2-window-live", 1120, 760, chrome: true) { LiveWindowDemo(call: Samples.live()) },
        Screen("2-window-live-hebrew", 1120, 760, chrome: true) { LiveWindowDemo(call: Samples.live(.hebrew, setting: .hebrew)) },
        Screen("2-window-side", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.live()) },
        Screen("2-window-side-answered", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.edited(Samples.live()) { $0.answers[$0.answers.count - 1].isSpent = true }, foldDelay: 0) },
        Screen("2-window-side-ending", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.edited(Samples.live()) { $0.endsAt = Date().addingTimeInterval(8.5); $0.answers[$0.answers.count - 1].isSpent = true }, foldDelay: 0) },
        Screen("2-window-side-catching-up", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.edited(Samples.live()) { $0.status = .finishing; $0.catchingUp = CatchingUp(sound: 900, timeLeft: 260, isOver: true); $0.answers[$0.answers.count - 1].isSpent = true }, foldDelay: 0) },
        Screen("2-window-side-behind", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.edited(Samples.live()) { $0.catchingUp = CatchingUp(sound: 170, timeLeft: 60, isOver: false) }) },
        Screen("2-window-side-hints", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.live(answers: [Samples.designHints])) },
        Screen("2-window-side-short", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.live(answers: [SuggestedAnswer(question: "Could we start on February 2nd?", text: "Yes: February 2nd works, let's start the Leeds pilot then.\nNo: February 2nd won't work for us, let's find another date.", state: .done)])) },
        Screen("3-window-side-report", 360, 820, chrome: true) { LiveWindowDemo(call: Samples.live(), selection: Samples.report.id) },
        Screen("1-window-side-before-call", 360, 820, chrome: true) { HistoryDemo(calls: Samples.history, selection: []) },
        Screen("2-window-live-reading-old-call", 1120, 760, chrome: true) { LiveWindowDemo(call: Samples.live(), selection: Samples.report.id) },

        // Lookups
        live("2-lookup-accounts", Samples.lookingUp([Samples.foundInAccounts])),
        live("2-lookup-web", Samples.lookingUp([Samples.foundOnWeb], answers: [])),
        live("2-lookup-looking", Samples.lookingUp([LookedUp(state: .looking)])),
        live("2-lookup-nothing", Samples.lookingUp([LookedUp(query: "when the Leeds contract ends", state: .nothing)])),
        live("2-lookup-failed", Samples.lookingUp([LookedUp(query: "when the Leeds contract ends", state: .failed("That took too long."))])),
        live("2-file-found", Samples.edited(Samples.lookingUp([Samples.foundInFiles])) { $0.files = [Samples.files[0]] }),
        live("2-file-hebrew", Samples.edited(Samples.live(.hebrew)) { $0.files = Samples.files; $0.lookups = [LookedUp(query: "תקופת הודעה מוקדמת", place: .files, facts: [.init(text: "אפשר לסיים את החוזה בהודעה של 60 יום מראש.", source: "הצעת מחיר לידס.docx, סיום ההסכם")])] }),
        Screen("2-file-window-side", 340, 820, chrome: true) { LiveWindowDemo(call: Samples.edited(Samples.lookingUp([Samples.foundInFiles])) { $0.files = Samples.files + [AttachedFile(name: "scan.pdf", state: .failed("This PDF is a scan: pictures of pages, without text to read."))] }) },
        Screen("1-before-call-files", 620, 980) { pre(Samples.edited(PreCall(apps: Samples.apps, account: Samples.account)) {
            $0.files = Samples.files + [AttachedFile(name: "minutes.pdf", state: .ready(note: "3 of 12 pages are pictures and can't be read.")), AttachedFile(name: "plan.md", state: .reading)]
            $0.typedFiles = [TypedFile(name: "Renewal offer 2027.pdf"), TypedFile(name: "notes.txt", problem: "There is no such file.")]
        }, CallSetup(appID: "chrome", userName: "Dana", background: "Renewal with Maya\n~/Documents/Renewal offer 2027.pdf\n/Users/dana/notes.txt")) },
        Screen("1-before-call-files-hebrew", 400, 980) { pre(Samples.edited(PreCall(apps: Samples.apps, account: Samples.account)) {
            $0.files = [Samples.files[1]]; $0.typedFiles = [TypedFile(name: "הצעת מחיר לידס.docx")]
        }, CallSetup(appID: "chrome", language: .hebrew, userName: "דנה", background: "חידוש החוזה\n~/Documents/הצעת מחיר לידס.docx")) },
        Screen("3-after-call-files", 760, 980) { report(Samples.edited(Samples.report) { $0.lookups = [Samples.foundInFiles]; $0.files = Samples.files.map(\.name) }) },
        live("2-lookup-hebrew", Samples.edited(Samples.live(.hebrew)) { $0.lookupPlaces = .init(accounts: true, web: true); $0.lookups = [Samples.foundHebrew] }),
        Screen("2-lookup-window-side", 340, 820, chrome: true) { LiveWindowDemo(call: Samples.lookingUp([Samples.foundInAccounts])) },
        Screen("3-after-call-lookups", 760, 980) { report(Samples.edited(Samples.report) { $0.lookups = [Samples.foundInAccounts, Samples.foundOnWeb] }) },

        // Naming a speaker
        live("2-names-transcript", Samples.edited(Samples.live()) { $0.transcript = Samples.named($0.transcript, ["Speaker 2", "Maya"]) }, tab: .transcript),
        Screen("2-names-field") { SpeakerNameField(was: "Speaker 2", rename: { _, _ in }, close: {}).background(Color(nsColor: .windowBackgroundColor)) },
        Screen("2-names-field-join") { SpeakerNameField(was: "Speaker 2", others: ["Maya"], typed: "maya ", rename: { _, _ in }, close: {}).background(Color(nsColor: .windowBackgroundColor)) },
        Screen("2-names-field-reserved") { SpeakerNameField(was: "Speaker 2", typed: "them", rename: { _, _ in }, close: {}).background(Color(nsColor: .windowBackgroundColor)) },
        Screen("2-names-field-hebrew") { SpeakerNameField(was: "מאיה", rename: { _, _ in }, close: {}).background(Color(nsColor: .windowBackgroundColor)) },

        Screen("2-short-480", 340, 480, chrome: true) { LiveWindowDemo(call: Samples.live()) },
        Screen("2-short-620", 340, 620, chrome: true) { LiveWindowDemo(call: Samples.lookingUp([Samples.foundInAccounts])) },
        Screen("2-short-hebrew", 340, 480, chrome: true) { LiveWindowDemo(call: Samples.live(.hebrew)) },

        // 3. After a call
        Screen("3-after-call", 760, 780) { report(Samples.report) },
        Screen("3-after-call-transcript", 760, 780) { report(Samples.report, tab: .transcript) },
        Screen("3-after-call-no-actions", 760, 560) { report(Samples.edited(Samples.report) { $0.actionItems = []; $0.decisions = [] }) },
        Screen("3-after-call-writing", 760, 360) { report(Samples.edited(Samples.report) { $0.state = .writing }) },
        Screen("3-after-call-not-written", 760, 560) { report(Samples.edited(Samples.report) { $0.state = .notWritten; $0.summary = Samples.notes.summary; $0.decisions = Samples.notes.decisions }) },
        Screen("3-after-call-app-quit", 760, 560) { report(Samples.edited(Samples.report) { $0.problem = .other("The meeting app quit, so Baruch stopped listening.") }) },
        Screen("3-after-call-mixed-transcript", 760, 780) { report(Samples.edited(Samples.report) { $0.transcript = Samples.timed(Samples.transcriptMixed, from: $0.date) }, tab: .transcript) },
        Screen("3-after-call-hebrew", 760, 780) { report(Samples.reportHebrew) },
        Screen("3-after-call-hebrew-transcript", 760, 780) { report(Samples.reportHebrew, tab: .transcript) },

        Screen("3-after-call-translation", 760, 780) { report(Samples.edited(Samples.report) { $0.transcript = Samples.translated(to: .hebrew).transcript }, tab: .translation) },

        // 4. History
        Screen("4-history", 1060, 760, chrome: true) { HistoryDemo(calls: Samples.history, selection: [Samples.report.id]) },
        Screen("4-history-search", 1060, 760, chrome: true) { HistoryDemo(calls: Samples.searchResults, search: "postcode", selection: [Samples.report.id]) },
        Screen("4-history-hebrew", 1060, 760, chrome: true) { HistoryDemo(calls: Samples.history, selection: [Samples.reportHebrew.id]) },
        Screen("4-history-pointed-at", 1060, 760, chrome: true) { HistoryDemo(calls: Samples.history, selection: [Samples.report.id], pointedAt: Samples.history[2].id) },
        Screen("4-history-several", 1060, 760, chrome: true) { HistoryDemo(calls: Samples.history, selection: Set(Samples.history[1...3].map(\.id))) },
        Screen("4-history-empty", 1060, 760, chrome: true) { HistoryDemo(calls: [], selection: []) },

        // 5. First run
        Screen("5-intro-1-call") { IntroView(page: 0) {} },
        Screen("5-intro-2-agent") { IntroView(page: 1) {} },
        Screen("5-intro-3-notes") { IntroView(page: 2) {} },
        Screen("5-usage-question") { UsageQuestionView(details: URL(string: "https://example.com")!, answer: { _ in }, close: {}) },
        setup("5-setup-not-downloaded", HebrewSetup(hasWhisper: true)),
        setup("5-setup-missing-whisper", HebrewSetup(hasWhisper: false)),
        setup("5-setup-downloading", HebrewSetup(hasWhisper: true, download: .running(0.42))),
        setup("5-setup-downloaded-missing-whisper", HebrewSetup(hasWhisper: false, download: .done)),
        setup("5-setup-failed", HebrewSetup(hasWhisper: true, download: .failed("The download stopped. Check your connection; it continues where it left off."))),
        setup("5-setup-tries-again", HebrewSetup(hasWhisper: true, download: .failed("The Internet connection appears to be offline."), triesAgain: true)),
        setup("5-setup-done", HebrewSetup(hasWhisper: true, download: .done)),

        // 6. Menu bar
        menu("6-menu-idle", call: nil),
        menu("6-menu-detected", call: nil, detected: Samples.apps[0]),
        menu("6-menu-listening", call: Samples.live()),
        menu("6-menu-paused", call: Samples.live(.hebrew, status: .paused)),
        Screen("6-menu-icons") { MenuIconsDemo() },

        // 7. Problems
        Screen("7-problem-permissions", 620, 960) { pre(PreCall(apps: [], account: Samples.account, problems: [.screenRecordingPermission, .microphonePermission]), CallSetup()) },
        Screen("7-problem-no-screen-permission", 620, 900) { pre(PreCall(apps: [], account: Samples.account, problems: [.screenRecordingPermission]), CallSetup(userName: "Dana")) },
        Screen("7-problem-claude-missing", 620, 840) { pre(PreCall(apps: Samples.apps, account: .notInstalled, problems: [.claudeNotInstalled]), CallSetup(appID: "chrome", userName: "Dana")) },
        Screen("7-problem-claude-logged-out", 620, 840) { pre(PreCall(apps: Samples.apps, account: .notLoggedIn, problems: [.claudeNotLoggedIn]), CallSetup(appID: "chrome", userName: "Dana")) },
        live("7-problem-usage-limit-live", Samples.live(problems: [.usageLimit(resets: Samples.day(0, 23, 59), .fiveHour)])),
        live("7-problem-usage-limit-model", Samples.live(problems: [.usageLimit(resets: Samples.day(3, 9, 0), .model("Opus"))])),
        live("7-problem-usage-limit-unknown", Samples.live(problems: [.usageLimit(resets: nil, .unknown("You've hit your limit · resets 3pm"))])),
        live("7-problem-paused", Samples.live(problems: [.paused(why: "API Error: 529 Overloaded. This is a server-side issue, usually temporary", onlyLookups: false)])),
        live("7-problem-lookups-paused", Samples.live(problems: [.paused(why: "The assistant took too long to reply. Check your internet connection.", onlyLookups: true)])),
        live("7-problem-logged-out-live", Samples.live(answers: [], notes: LiveNotes(), problems: [.claudeNotLoggedIn])),
        Screen("7-problem-usage-limit-after", 760, 420) { report(Samples.edited(Samples.report) { $0.state = .failed(.usageLimit(resets: Samples.day(3, 9, 0), .weekly)) }) },

        Screen("8-app-icon") { AppIconDemo() },
    ]

    static let fileActions = FileActions(add: { _ in }, remove: { _ in })
    static let liveActions = {
        var actions = LiveCallActions(stop: {}, answerNow: {}, updateNotes: {}, answerAutomatically: { _ in }, copy: { _ in }, fix: { _ in })
        actions.lookUp = {}
        actions.files = fileActions
        actions.setLooksThingsUp = { _ in }
        actions.setSearchesWeb = { _ in }
        actions.renameSpeaker = { _, _ in }
        actions.translate = { _ in }
        actions.translationDownloaded = {}
        actions.makePrivate = {}
        return actions
    }()
    static let reportActions = CallReportActions(copy: {}, email: {}, shared: { "" }, exportMarkdown: {}, retry: {}, delete: {}, rename: { _ in }, fix: { _ in })

    /// Below the form: an update, and the line about screenshots, which is there only while windows are hidden.
    private static func notices() -> some View {
        pre(PreCall(apps: Samples.apps, account: Samples.account), CallSetup(userName: "Dana"))
            .environment(\.updateOnStart, UpdateOnStart(version: "0.7") {})
            .environment(\.explainsScreenPrivacy, true)
            .onAppear { ScreenPrivacy.shared.start() }
    }

    private static func pre(_ model: PreCall, _ setup: CallSetup) -> PreCallDemo { PreCallDemo(model: model, setup: setup) }

    private static func live(_ name: String, _ call: LiveCall, tab: LivePanelView.Tab = .notes, width: CGFloat = 400, height: CGFloat = 760) -> Screen {
        Screen(name, width, height) { LivePanelView(call, levels: { Samples.levels }, tab: tab, actions: liveActions) }
    }

    private static func report(_ report: CallReport, tab: CallReportView.Tab = .notes) -> CallReportView {
        CallReportView(report, tab: tab, actions: Screens.reportActions)
    }

    private static func setup(_ name: String, _ model: HebrewSetup) -> Screen {
        Screen(name) { HebrewSetupView(model, actions: .init(download: {}, cancelDownload: {}, checkWhisper: {}, close: {})) }
    }

    private static let privateActions = PrivateSetupActions(download: {}, cancelDownload: {}, useApple: {}, delete: {}, close: {})
    private static func privately(_ name: String, _ model: PrivateSetup) -> Screen { Screen(name) { PrivateSetupView(model, actions: privateActions) } }

    private static func menu(_ name: String, call: LiveCall?, detected: MeetingApp? = nil, isPrivate: Bool = false) -> Screen {
        Screen(name) {
            MenuBarView(call: call, detectedApp: detected, recent: Samples.history, isPrivate: isPrivate,
                        actions: .init(start: {}, stop: {}, openMain: {}, quit: {}, open: { _ in }, settings: {}))
        }
    }
}

struct PreCallDemo: View {
    let model: PreCall
    @State var setup: CallSetup

    var body: some View {
        PreCallView(model, setup: $setup, actions: PreCallActions(start: {}, refreshApps: {}, improveHebrew: {}, fix: { _ in }, startMicrophoneOnly: {}, files: Screens.fileActions))
    }
}

struct HistoryDemo: View {
    let calls: [PastCall]
    @State var search = ""
    @State var selection: Set<PastCall.ID>
    var pointedAt: PastCall.ID?

    var body: some View {
        LibraryView(calls: calls, search: $search, selection: $selection, pointedAt: pointedAt, delete: { _ in }) {
            if selection.count > 1 {
                SelectedCallsView(count: selection.count, delete: {})
            } else if selection.isEmpty {
                PreCallDemo(model: PreCall(apps: Samples.apps, account: Samples.account), setup: CallSetup(appID: "chrome", userName: "Dana"))
            } else {
                CallReportView(selection == [Samples.reportHebrew.id] ? Samples.reportHebrew : Samples.report,
                               actions: Screens.reportActions)
                    .id(selection)
            }
        }
    }
}

/// The main window during a call.
struct LiveWindowDemo: View {
    let call: LiveCall
    @State var search = ""
    @State var selection: Set<UUID>
    private let id = UUID()

    private let foldDelay: Double

    init(call: LiveCall, selection: UUID? = nil, foldDelay: Double = 5) {
        self.call = call
        self.foldDelay = foldDelay
        _selection = State(initialValue: [selection ?? id])
    }

    var body: some View {
        LibraryView(calls: Samples.history, ongoing: OngoingCall(id: id, title: call.title, status: call.status, clock: call.clock),
                    search: $search, selection: $selection, delete: { _ in }) {
            if selection == [Samples.report.id] {
                CallReportView(Samples.report, actions: Screens.reportActions)
            } else {
                LivePanelView(call, levels: { Samples.levels }, foldDelay: foldDelay, actions: Screens.liveActions)
            }
        }
    }
}

struct MenuIconsDemo: View {
    private let states: [(String, MenuBarIcon)] = [
        ("Idle", MenuBarIcon(status: nil)), ("Call detected", MenuBarIcon(status: nil, callDetected: true)),
        ("Listening", MenuBarIcon(status: .listening)), ("Paused", MenuBarIcon(status: .paused)),
    ]

    var body: some View {
        HStack(spacing: 28) {
            ForEach(states, id: \.0) { state in
                VStack(spacing: 8) {
                    state.1
                    Text(state.0).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16).background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The icon large, then at exactly 128, 64, 32 and 16 pixels (screens are rendered at 2x).
struct AppIconDemo: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            ForEach([512, 128, 64, 32, 16], id: \.self) { pixels in
                if let image = try? Shots.iconImage(pixels: pixels) { Image(decorative: image, scale: 2).interpolation(.none) }
            }
        }
        .padding(24).background(Color(nsColor: .windowBackgroundColor))
    }
}
