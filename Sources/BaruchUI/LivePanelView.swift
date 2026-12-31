import SwiftUI
import Translation

/// What the live view can do. A nil action hides its control.
public struct LiveCallActions {
    var stop, answerNow, updateNotes: @MainActor () -> Void
    var answerAutomatically: @MainActor (Bool) -> Void
    var copy: @MainActor (String) -> Void
    var fix: @MainActor (Problem) -> Void
    var pause, resume: (@MainActor () -> Void)?
    var share: (@MainActor (ShareSource.ID?) -> Void)?
    var setLanguage: (@MainActor (LanguageSetting) -> Void)?
    var keepListening: @MainActor () -> Void
    public var files: FileActions?
    /// Looks up what was just said.
    public var lookUp: (@MainActor () -> Void)?
    /// Turn lookups, and those on the web, on or off.
    public var setLooksThingsUp, setSearchesWeb: (@MainActor (Bool) -> Void)?
    /// Gives a speaker another name, for the rest of the call too.
    public var renameSpeaker: RenameSpeaker?
    /// Translates this call to another language, or stops with nil.
    public var translate: (@MainActor (LanguageSetting?) -> Void)?
    /// The languages that `LiveTranslation.State.needsDownload` asked for are there now.
    public var translationDownloaded: (@MainActor () -> Void)?
    /// Keeps the rest of the call from every AI. There is no way back.
    public var makePrivate: (@MainActor () -> Void)?

    /// `share(nil)` means the user stopped presenting.
    public init(stop: @escaping @MainActor () -> Void, answerNow: @escaping @MainActor () -> Void, updateNotes: @escaping @MainActor () -> Void,
                answerAutomatically: @escaping @MainActor (Bool) -> Void, copy: @escaping @MainActor (String) -> Void,
                fix: @escaping @MainActor (Problem) -> Void,
                pause: (@MainActor () -> Void)? = nil, resume: (@MainActor () -> Void)? = nil,
                share: (@MainActor (ShareSource.ID?) -> Void)? = nil, setLanguage: (@MainActor (LanguageSetting) -> Void)? = nil,
                keepListening: @escaping @MainActor () -> Void = {}) {
        self.keepListening = keepListening
        (self.stop, self.answerNow, self.updateNotes, self.answerAutomatically) = (stop, answerNow, updateNotes, answerAutomatically)
        (self.copy, self.fix) = (copy, fix)
        (self.pause, self.resume, self.share, self.setLanguage) = (pause, resume, share, setLanguage)
    }
}

/// The call while it runs, with what to say now at the top: the answer while a question is open, then questions to ask.
/// Once answered, the answer folds to one line. Below are the tabs: the summary, the transcript, and the transcript in the
/// user's language when others speak another. Everything else is in the menu. The answer is at the top and grows downwards, so
/// its lines stay put while it is written. Each tab holds still while scrolled, and is as it was when the user comes back to it.
public struct LivePanelView: View {
    @Environment(\.agentsReadPrivateCalls) private var agentsReadPrivate
    let call: LiveCall
    let levels: @MainActor () -> AudioLevels
    let actions: LiveCallActions
    @State private var tab: Tab
    /// Tabs opened before. They stay in place, unseen, so each keeps where it was scrolled to.
    @State private var opened: Set<Tab> = []
    /// The user asked for a translation, so its tab opens once there is one.
    @State private var awaitsTranslation = false
    /// The earlier answer being looked at; nil follows the latest.
    @State private var heldAnswer: SuggestedAnswer.ID?
    @State private var height: CGFloat = 740
    /// The answer shown as one line, because the user has replied.
    @State private var foldedAnswer: SuggestedAnswer.ID?
    /// Opened again by the user, so it stays open.
    @State private var openedAnswer: SuggestedAnswer.ID?
    /// The result the user put away. The next one shows again.
    @State private var hiddenLookup: LookedUp.ID?
    @State private var isPicking = false
    @State private var asksToMakePrivate = false
    private let foldDelay: Double
    private struct FoldKey: Equatable { let id: UUID, isSpent: Bool }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public enum Tab: Sendable { case notes, transcript, translation }

    /// `levels` is a closure because it changes many times a second: only the meters read it, so only they redraw.
    public init(_ call: LiveCall, levels: @escaping @MainActor () -> AudioLevels, tab: Tab = .notes, foldDelay: Double = 5, actions: LiveCallActions) {
        self.foldDelay = foldDelay
        (self.call, self.levels, self.actions) = (call, levels, actions)
        self._tab = State(initialValue: tab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 0) {
                // In a short window this part scrolls, or it would push the header and the footer out.
                FadingScroll(newest: call.currentAnswerID ?? call.answers.last?.id) {
                    VStack(spacing: 0) {
                        if call.isPrivate { privacyNote } else { answersSwitch }
                        if let reason = call.microphoneOnly { microphoneOnly(reason).padding(.horizontal, 16).padding(.bottom, 10) }
                        ForEach(call.problems, id: \.self) {
                            ProblemBanner($0, compact: true, onFix: actions.fix).padding(.horizontal, 12).padding(.bottom, 10)
                        }
                        if let late = call.catchingUp { catchingUp(late).padding(.horizontal, 12).padding(.bottom, 10) }
                        if let endsAt = call.endsAt { ending(at: endsAt).padding(.horizontal, 12).padding(.bottom, 10) }
                        if let files = actions.files, !call.files.isEmpty {
                            ScrollView {
                                VStack(spacing: 6) { ForEach(call.files) { FileRow(file: $0, remove: files.remove) } }
                            }
                            .scrollBounceBehavior(.basedOnSize).frame(maxHeight: height * 0.14).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16).padding(.bottom, 10)
                        }
                        if let index = answerIndex {
                            let answer = call.answers[index]
                            Group {
                                if foldedAnswer == answer.id, heldAnswer == nil {
                                    FoldedAnswer(answer: answer) { foldedAnswer = nil; openedAnswer = answer.id }
                                } else {
                                    AnswerCard(answer: answer, translation: answer.question.flatMap { call.translation.questions[$0] }, isCurrent: index == currentIndex, maxHeight: height * 0.5, copy: actions.copy) { heldAnswer = nil }
                                }
                            }
                            .padding(.horizontal, 12).padding(.bottom, 12)
                            // The user may still be reading it out, so it waits a little after they start talking.
                            .task(id: FoldKey(id: answer.id, isSpent: answer.isSpent)) {
                                guard answer.isSpent, openedAnswer != answer.id else { return }
                                try? await Task.sleep(for: .seconds(foldDelay))
                                if !Task.isCancelled { foldedAnswer = answer.id }
                            }
                        }
                        if showsLookup, let lookup = call.lookups.last {
                            LookupCard(lookup: lookup, maxHeight: height * 0.3) { hiddenLookup = lookup.id }
                                .padding(.horizontal, 12).padding(.bottom, 12)
                        }
                        if !call.notes.followUps.isEmpty { FollowUps(items: Array(call.notes.followUps.prefix(2)), translations: call.translation.questions) }
                    }
                }
                .layoutPriority(1)
                tabs
                ZStack {
                    page(.notes) { NotesTab(call: call) }
                    page(.transcript) { TranscriptTab(lines: call.transcript, drafts: call.drafts, rename: actions.renameSpeaker) }
                    if call.translation.isShown {
                        page(.translation) {
                            VStack(spacing: 0) {
                                if case .needsDownload(let from, let to) = call.translation.state {
                                    LanguageDownload(from: from, to: to, done: actions.translationDownloaded).id(from + to)
                                        .padding(.horizontal, 12).padding(.bottom, 10)
                                }
                                TranscriptTab(lines: call.transcript, isTranslated: true, rename: actions.renameSpeaker)
                            }
                        }
                    }
                }
                .frame(minHeight: 100, maxHeight: .infinity)
            }
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: answerIndex)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: foldedAnswer)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: call.lookups.last?.id)
            footer
        }
        .frame(minWidth: 320, idealWidth: 360, minHeight: 340, idealHeight: 740)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .background(Theme.window)
        .background { shortcuts }
        .onChange(of: tab) { old, _ in
            opened.insert(old)
            awaitsTranslation = false
        }
        .onChange(of: call.translation.isShown) {
            if !call.translation.isShown {
                opened.remove(.translation)
                if tab == .translation { tab = .transcript }
            } else if awaitsTranslation { tab = .translation }
        }
        .modifier(TakesFiles(actions: takesFiles ? actions.files : nil, isPicking: $isPicking))
        .alert("Make this call private?", isPresented: $asksToMakePrivate) {
            Button("Make Private") { actions.makePrivate?() }
            Button("Cancel", role: .cancel) {}
        } message: {
            agentsReadPrivate ? Text("From now on Baruch sends nothing said to an AI, but AI agents you connected can read this call, because you allowed that in Settings. The notes and answers so far are deleted, and this Mac writes the notes after the call. What was already sent can't be taken back, and you can't undo this.")
                : Text("From now on nothing said goes to an AI. Its notes and answers so far are deleted, and this Mac writes the notes after the call. What was already sent can't be taken back, and you can't undo this.")
        }
        .tint(Theme.accent)
    }

    private var currentIndex: Int? { call.answers.firstIndex { $0.id == call.currentAnswerID } ?? call.answers.indices.last }
    private var answerIndex: Int? { call.answers.firstIndex { $0.id == heldAnswer } ?? currentIndex }
    private var showsLookup: Bool { call.lookups.last.map { $0.id != hiddenLookup } ?? false }
    private var canAsk: Bool { call.status == .listening && call.hasClaude }
    /// Not once the call is over: the files go with it.
    private var takesFiles: Bool { ![.preparing, .finishing].contains(call.status) }
    /// One at a time.
    private var canLookUpNow: Bool { canAsk && call.canLookUp && call.lookups.last?.state != .looking }

    // MARK: Tabs

    private var shownTab: Tab {
        switch tab {
        case .translation where !call.translation.isShown: .transcript
        case .notes where call.isPrivate: .transcript  // There are none during the call.
        default: tab
        }
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            PillTabs(title: "Show", options: (call.isPrivate ? [] : [(String(localized: "Summary"), Tab.notes)]) + [(String(localized: "Transcript"), .transcript)]
                + (call.translation.isShown ? [(String(localized: "Translation"), Tab.translation)] : []),
                     selection: Binding { shownTab } set: { tab = $0 })
                .fixedSize()
            Spacer(minLength: 0)
            if call.translation.language == nil, !call.translation.choices.isEmpty, actions.translate != nil {
                Menu {
                    Section("Read the call in") {
                        ForEach(call.translation.choices) { choice in Button(choice.label) { translate(to: choice) } }
                    }
                } label: { Label("Translate", systemImage: "translate") }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PillButtonStyle(kind: .quiet)).fixedSize()
                    .help("Read this call in another language")
            }
        }
        .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 10)
    }

    private func translate(to language: LanguageSetting?) {
        awaitsTranslation = language != nil
        actions.translate?(language)
        if language != nil, call.translation.isShown { tab = .translation }
    }

    @ViewBuilder private func page(_ page: Tab, @ViewBuilder content: () -> some View) -> some View {
        if shownTab == page || opened.contains(page) {
            content()
                .opacity(shownTab == page ? 1 : 0)
                .allowsHitTesting(shownTab == page)
                .accessibilityHidden(shownTab != page)
        }
    }

    private func stepAnswer(by step: Int) {
        guard let index = answerIndex, call.answers.indices.contains(index + step) else { return }
        heldAnswer = index + step == currentIndex ? nil : call.answers[index + step].id
    }

    private func catchingUp(_ late: CatchingUp) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(late.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Text(late.detail).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .card()
        .accessibilityElement(children: .combine)
    }

    private func ending(at date: Date) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("The call seems to be over").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Writing the notes in \(Text(timerInterval: Date.now...max(date, .now), countsDown: true, showsHours: false).monospacedDigit())")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            Button("Keep listening", action: actions.keepListening).buttonStyle(PillButtonStyle())
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .card()
        .accessibilityElement(children: .contain)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            ListeningIndicator(status: call.status)
            ElapsedTime(clock: call.clock)
            Spacer(minLength: 0)
            if call.status == .paused, let resume = actions.resume {
                Button("Resume", systemImage: "play.fill", action: resume).buttonStyle(PillButtonStyle())
            }
            Button("Stop", systemImage: "stop.fill", action: actions.stop)
                .buttonStyle(PillButtonStyle()).fixedSize().help("Stop and write up the notes (⌘.)").keyboardShortcut(".")
                .disabled(call.status == .preparing || call.status == .finishing)
            if actions.files != nil {
                Button("Add files…", systemImage: "paperclip") { isPicking = true }
                    .buttonStyle(IconButtonStyle()).disabled(!takesFiles)
                    .help("Add files that \(Brand.name) looks in during the call. You can also drop them here.")
            }
            menu
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
    }

    /// Always in sight, so it is plain whether answers will come by themselves. Off, they still come when asked for.
    private var answersSwitch: some View {
        HStack(spacing: 14) {
            Toggle("Proactive mode", isOn: Binding { call.answersAutomatically } set: { actions.answerAutomatically($0) })
                .toggleStyle(PillSwitchStyle())
                .help(proactiveDetail).accessibilityHint(proactiveDetail)
            if let lookUp = actions.lookUp, call.canLookUp {
                Button("Look it up", systemImage: "magnifyingglass", action: lookUp)
                    .buttonStyle(PillButtonStyle()).fixedSize().disabled(!canLookUpNow)
                    .help("Look up what was just said (⌘K)")
                    .accessibilityHint("Looks up what was just said")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    /// Always in sight, in place of the switch for what an AI does.
    private var privacyNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.brandText).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Private").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Group {
                    if case .since(let name) = call.privacy {
                        agentsReadPrivate ? Text("Baruch sends nothing more to an AI, but AI agents you connected can read this call. What \(name) already got can't be taken back. The notes come after the call.")
                            : Text("Nothing more leaves this Mac. What \(name) already got can't be taken back. The notes come after the call.")
                    } else { agentsReadPrivate ? Text("AI agents you connected can read this call. The notes come after it.") : Text("Nothing said leaves this Mac. The notes come after the call.") }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .accessibilityElement(children: .combine)
    }

    private var proactiveDetail: Text {
        Text("Suggests answers and keeps a summary as people talk. Off, the notes come after the call.")
    }

    /// Stays all through the call, or it would look as if the others on a call said nothing.
    private func microphoneOnly(_ reason: MicrophoneOnly) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "mic.fill").font(.system(size: 11)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Only the microphone is heard").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Group {
                    switch reason {
                    case .chosen: Text("You chose this for people in one room. No app is recorded.")
                    case .noPermission: Text("\(Brand.name) isn't allowed to record the sound of apps, so others on a call may be missing.")
                    }
                    if !call.knowsUserVoice, call.answersAutomatically, call.hasClaude {
                        Text("\(Brand.name) doesn't know your voice yet, so suggested answers only come when you ask for one.")
                    }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var menu: some View {
        Menu {
            if !call.isPrivate {
                Button("Answer what was just said", action: actions.answerNow).disabled(!canAsk)
            }
            if call.answers.count > 1 {
                Button("Earlier answer") { stepAnswer(by: -1) }.disabled(answerIndex == 0)
                Button("Later answer") { stepAnswer(by: 1) }.disabled(answerIndex == call.answers.count - 1)
            }
            if !call.isPrivate {
                Divider()
                Button("Update the summary now", action: actions.updateNotes).disabled(!canAsk || call.isUpdatingNotes)
            }
            if let pause = actions.pause { Button("Pause listening", action: pause).disabled(call.status != .listening) }
            if !call.lookupPlaces.isEmpty, let setLooksThingsUp = actions.setLooksThingsUp {
                Section("For this call only") {
                    Toggle(call.answersAutomatically ? "Look things up" : "Look things up when I ask", isOn: Binding { call.looksThingsUp } set: { setLooksThingsUp($0) })
                    if call.lookupPlaces.web, let setSearchesWeb = actions.setSearchesWeb {
                        Toggle("Search the web too", isOn: Binding { call.searchesWeb } set: { setSearchesWeb($0) }).disabled(!call.looksThingsUp)
                    }
                }
            }
            if let setLanguage = actions.setLanguage {
                Picker("Language", selection: Binding { call.language } set: { setLanguage($0) }) {
                    ForEach(LanguageSetting.allCases) { option in
                        Text(option == .automatic ? call.detectedLanguage.map { String(localized: "Automatic (\($0.label) now)") } ?? option.label : option.label).tag(option)
                    }
                }
            }
            if !call.translation.choices.isEmpty, actions.translate != nil {
                Picker("Translate to", selection: Binding { call.translation.language } set: { translate(to: $0) }) {
                    Text("None").tag(LanguageSetting?.none)
                    ForEach(call.translation.choices) { Text($0.label).tag(Optional($0)) }
                }
            }
            if let share = actions.share {
                Picker("I'm sharing", selection: Binding { call.sharingID } set: { share($0) }) {
                    Text("Nothing").tag(ShareSource.ID?.none)
                    Section("Windows") { sources(.window) }
                    Section("Displays") { sources(.display) }
                }
            }
            Divider()
            if actions.makePrivate != nil, !call.isPrivate { Button("Make This Call Private…") { asksToMakePrivate = true }.disabled(call.status == .preparing) }
            SettingsLink { Text("Settings…") }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle())
        .fixedSize()
        .help("More")
    }

    private func sources(_ kind: ShareSource.Kind) -> some View {
        ForEach(call.shareSources.filter { $0.kind == kind }) { Text($0.name).tag(Optional($0.id)) }
    }

    /// Shortcuts inside a closed menu don't fire, so they live on buttons nobody sees.
    private var shortcuts: some View {
        Group {
            Button(String()) { if canAsk { actions.answerNow() } }.keyboardShortcut(.return)
            Button(String()) { if canAsk && !call.isUpdatingNotes { actions.updateNotes() } }.keyboardShortcut("r")
            Button(String()) { if canLookUpNow { actions.lookUp?() } }.keyboardShortcut("k")
            Button(String()) { stepAnswer(by: -1) }.keyboardShortcut("[")
            Button(String()) { stepAnswer(by: 1) }.keyboardShortcut("]")
            Button(String()) { tab = .notes }.keyboardShortcut("1")
            Button(String()) { tab = .transcript }.keyboardShortcut("2")
            Button(String()) { if call.translation.isShown { tab = .translation } }.keyboardShortcut("3")
            if let toggle = call.status == .paused ? actions.resume : call.status == .listening ? actions.pause : nil {
                Button(String(), action: toggle).keyboardShortcut("p")
            }
        }
        .opacity(0).accessibilityHidden(true)
    }

    // MARK: Footer

    /// The last line heard and the meters show that Baruch is keeping up.
    private var footer: some View {
        let line = call.transcript.last, translation = shownTab == .translation ? line?.translation : nil
        let text = translation ?? line?.text
        return HStack(spacing: 10) {
            Text(text ?? String(localized: "Nothing heard yet")).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head)
                .directed(by: text ?? "").environment(\.blockLanguage, translation == nil ? line?.language : nil)
                .accessibilityLabel(text.map { String(localized: "Last heard: \($0)") } ?? String(localized: "Nothing heard yet"))
            HStack(spacing: 8) {
                LevelMeters(active: call.status == .listening, microphoneOnly: call.microphoneOnly != nil, levels: levels)
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .overlay(alignment: .top) { Divider().overlay(Theme.border) }
    }
}

private struct LevelMeters: View {
    let active: Bool
    let microphoneOnly: Bool
    let levels: @MainActor () -> AudioLevels

    var body: some View {
        let now = active ? levels() : AudioLevels()
        LevelMeter(side: .me, label: microphoneOnly ? String(localized: "Microphone") : Side.me.label, level: now.me)
        if !microphoneOnly { LevelMeter(side: .them, label: Side.them.label, level: now.them) }
    }
}

// MARK: Suggested answer

/// An answer the user has used, out of the way but one click from coming back.
private struct FoldedAnswer: View {
    let answer: SuggestedAnswer
    let open: @MainActor () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.brandText)
                Text(answer.question ?? answer.text).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .directed(by: answer.question ?? answer.text)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Theme.fill, in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show this answer again")
        .accessibilityLabel(String(localized: "Answered: \(answer.question ?? answer.text)"))
    }
}

/// As tall as what it says, up to `maxHeight`: one line for a quick question, a list of hints for a big one.
private struct AnswerCard: View {
    let answer: SuggestedAnswer
    /// Of the question.
    let translation: String?
    let isCurrent: Bool
    let maxHeight: CGFloat
    let copy: @MainActor (String) -> Void
    let showCurrent: @MainActor () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(answer.question ?? String(localized: "Suggested answer"))
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .directed(by: answer.question ?? "")
                        .help(answer.question ?? "")
                        .accessibilityLabel(answer.question.map { String(localized: "They asked: \($0)") } ?? String(localized: "Suggested answer"))
                    if let translation { SmallTranslation(text: translation).lineLimit(2).help(translation) }
                }
                .padding(.top, 7)
                if !isCurrent { Button("Back to current", action: showCurrent).buttonStyle(PillButtonStyle(kind: .quiet)).fixedSize() }
                CopyButton { copy(answer.hints.isEmpty ? answer.text : answer.hints.map { "- \($0.text)" }.joined(separator: "\n")) }
                    .buttonStyle(IconButtonStyle()).help("Copy this answer")
                    .opacity(answer.state == .done ? 1 : 0).disabled(answer.state != .done)
            }
            FadingScroll(maxHeight: maxHeight) { content }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 6).padding(.bottom, 14)
        .card(fill: Theme.brandWash, border: Theme.brandBorder)
        .id(answer.id)
        .transition(.opacity)
    }

    @ViewBuilder private var content: some View {
        if case .failed(let reason) = answer.state {
            Text(reason).font(.system(size: 13)).foregroundStyle(Theme.redText)
        } else if !answer.hints.isEmpty {
            hints
        } else if answer.text.isEmpty && answer.state != .notSure {
            Text("Thinking…").font(.system(size: 14)).foregroundStyle(Theme.muted)
        } else {
            answerText
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundStyle(answer.isSpent ? Theme.muted : answer.state == .notSure ? Theme.body : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .directed(by: answer.text)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// Covered points are ticked and fade; the next one stands out.
    private var hints: some View {
        let next = answer.hints.firstIndex { !$0.isCovered }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(answer.hints.enumerated()), id: \.offset) { index, hint in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: hint.isCovered ? "checkmark" : index == next ? "arrow.forward" : "circle.fill")
                        .font(.system(size: hint.isCovered || index == next ? 10 : 4, weight: .semibold))
                        .foregroundStyle(hint.isCovered ? Theme.muted : Theme.brandText)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Text(hint.text)
                        .font(.system(size: 13, weight: index == next ? .medium : .regular))
                        .foregroundStyle(hint.isCovered ? Theme.muted : index == next ? Theme.text : Theme.body)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel(hint.isCovered ? String(localized: "Covered: \(hint.text)") : hint.text)
                }
                .directed(by: hint.text)
            }
        }
        .environment(\.blockLanguage, CallTextDirection.language(of: answer.hints.map(\.text)))
        .animation(reduceMotion || answer.state == .streaming ? nil : .easeOut(duration: 0.25), value: answer.hints)
    }

    private var answerText: Text {
        guard answer.state == .streaming else { return Text(answer.text) }
        var caret = AttributedString(" ▍")
        caret.foregroundColor = Theme.accent
        return Text(AttributedString(answer.text) + caret)
    }
}

// MARK: Looked up

/// What was found while people talked. It looks unlike an answer, because it isn't something to say.
private struct LookupCard: View {
    let lookup: LookedUp
    let maxHeight: CGFloat
    let hide: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SectionLabel("Looked up")
                if !lookup.query.isEmpty {
                    Label(place.words, systemImage: place.icon)
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if lookup.state != .looking {
                    Button("Hide", systemImage: "xmark", action: hide).buttonStyle(IconButtonStyle()).help("Hide this result")
                }
            }
            .frame(minHeight: 28)
            if !lookup.query.isEmpty {
                Text(lookup.query).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
                    .directed(by: lookup.query).help(lookup.query)
                    .accessibilityLabel(String(localized: "Looked for: \(lookup.query)"))
            }
            FadingScroll(maxHeight: maxHeight) { content }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 4).padding(.bottom, 12)
        .card()
        .accessibilityElement(children: .contain)
        .id(lookup.id)
        .transition(.opacity)
    }

    private var place: (words: LocalizedStringKey, icon: String) {
        switch lookup.place {
        case .accounts: ("In your accounts", "tray.full")
        case .web: ("On the web", "globe")
        case .files: ("In your files", "doc.text")
        case .call: ("About this call", "text.magnifyingglass")
        }
    }

    @ViewBuilder private var content: some View {
        switch lookup.state {
        case .looking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking it up…").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
        case .nothing: Text("Nothing found.").font(.system(size: 13)).foregroundStyle(Theme.muted)
        case .failed(let reason):
            Text(reason).font(.system(size: 13)).foregroundStyle(Theme.redText).fixedSize(horizontal: false, vertical: true)
        case .found: LookedUpFacts(facts: lookup.facts)
        }
    }
}

// MARK: Notes

private struct NotesTab: View {
    let call: LiveCall
    /// What is on screen while the user is scrolled down; nil shows `notes` as they change.
    @State private var held: LiveNotes?
    @State private var scroll = ScrollPosition()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var notes: LiveNotes { call.notes }
    private var shown: LiveNotes { held ?? notes }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if shown.summary.isEmpty {
                    Text(!call.answersAutomatically ? "Proactive mode is off. The notes come after the call." : call.hasClaude ? "The first summary comes after about a minute." : "The summary starts once the assistant is ready. The transcript is being saved.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                } else {
                    section("So far") { SummaryText(text: shown.summary, spacing: 6) }
                }
                if !shown.decisions.isEmpty { section("Decided") { BulletList(items: shown.decisions, size: 12) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16)
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 8 } action: { _, scrolled in
            held = scrolled ? shown : nil
        }
        .overlay(alignment: .top) {
            if let held, held != notes {
                Button("New notes", systemImage: "arrow.up") {
                    self.held = nil
                    scroll.scrollTo(edge: .top)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: shown)
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            content()
        }
    }
}

/// Questions the user could ask, right under the answer, since both are things to say.
private struct FollowUps: View {
    let items: [String]
    let translations: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("You could ask")
            ForEach(Array(items.enumerated()), id: \.offset) { _, text in
                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                        .font(.system(size: 13)).foregroundStyle(Theme.text).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .directed(by: text)
                    if let translation = translations[text] { SmallTranslation(text: translation).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 14)
        .environment(\.blockLanguage, CallTextDirection.language(of: items))
    }
}

/// What a question means, under the question, which is there to be said or answered as it is.
private struct SmallTranslation: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.muted).textSelection(.enabled)
            .directed(by: text)
            .environment(\.blockLanguage, nil)  // The block is in the other language.
    }
}

// MARK: Translation

/// macOS downloads a language only after asking the user, in a sheet of its own.
private struct LanguageDownload: View {
    let from, to: String
    let done: (@MainActor () -> Void)?
    @State private var request: TranslationSession.Configuration?
    @State private var isRunning = false
    @State private var failure: String?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Translation needs a download").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Group {
                    if let failure { Text(failure).foregroundStyle(Theme.redText) } else {
                        Text("macOS translates \(name(from)) to \(name(to)) on this Mac once it has both languages.").foregroundStyle(Theme.muted)
                    }
                }
                .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isRunning { ProgressView().controlSize(.small) } else {
                Button(failure == nil ? "Download" : "Try again", action: start).buttonStyle(PillButtonStyle()).fixedSize()
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .card()
        .accessibilityElement(children: .contain)
        .translationTask(request) { session in
            nonisolated(unsafe) let session = session  // Nothing else has it.
            do {
                try await session.prepareTranslation()
                finish(nil)
            } catch { finish(error) }
        }
    }

    private func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }

    private func start() {
        (isRunning, failure) = (true, nil)
        guard request == nil else { request?.invalidate(); return }
        let (from, to) = (Locale.Language(identifier: from), Locale.Language(identifier: to))
        // The engine that will translate, or macOS may download for its other one.
        if #available(macOS 26.4, *) { request = .init(source: from, target: to, preferredStrategy: .highFidelity) }
        else { request = .init(source: from, target: to) }
    }

    private func finish(_ error: (any Error)?) {
        isRunning = false
        guard let error else { done?(); return }
        if error is CancellationError || (error as? CocoaError)?.code == .userCancelled { return }
        failure = error.localizedDescription
    }
}

// MARK: Transcript

private struct TranscriptTab: View {
    let lines: [TranscriptLine]
    var drafts: [LiveDraftText] = []
    var isTranslated = false
    let rename: RenameSpeaker?
    /// Typing a name: the line it belongs to must not move away.
    @State private var isNaming = false
    /// Follows the newest line until the user scrolls up.
    @State private var following = true
    @State private var scroll = ScrollPosition()

    private struct Metrics: Equatable { var offset, bottomGap: CGFloat }

    var body: some View {
        if lines.isEmpty, drafts.isEmpty {
            Text("What people say appears here.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                TranscriptList(lines: lines, drafts: drafts, isTranslated: isTranslated, rename: rename) { isNaming = $0 }.padding(.horizontal, 16).padding(.bottom, 16)
            }
            .scrollPosition($scroll)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(following && !isNaming ? .bottom : .top, for: .sizeChanges)
            .onChange(of: isNaming) { if !isNaming, following { scroll.scrollTo(edge: .bottom) } }
            .onScrollGeometryChange(for: Metrics.self) {
                Metrics(offset: $0.contentOffset.y, bottomGap: $0.contentSize.height - $0.visibleRect.maxY)
            } action: { old, new in
                // Growth only ever moves the offset down, so moving up means the user scrolled. The height can't be part
                // of the test: the lazy stack revises its estimate in the same update.
                if isNaming { return }
                if new.bottomGap < 4 { following = true } else if new.offset < old.offset { following = false }
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button("Latest", systemImage: "arrow.down") {
                        following = true
                        scroll.scrollTo(edge: .bottom)
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, 12)
                }
            }
        }
    }
}
