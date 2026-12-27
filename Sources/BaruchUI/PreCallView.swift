import SwiftUI

public struct PreCallActions {
    var start, refreshApps, improveHebrew, startMicrophoneOnly: @MainActor () -> Void
    var fix: @MainActor (Problem) -> Void
    var files: FileActions?
    var typeBackground: (@MainActor (String) -> Void)?

    /// Without `files` none can be added. `typeBackground` gets what the user writes in the background notes, and must put it
    /// in the setup; what comes from elsewhere never goes through it.
    public init(start: @escaping @MainActor () -> Void, refreshApps: @escaping @MainActor () -> Void,
                improveHebrew: @escaping @MainActor () -> Void, fix: @escaping @MainActor (Problem) -> Void,
                startMicrophoneOnly: @escaping @MainActor () -> Void, files: FileActions? = nil, typeBackground: (@MainActor (String) -> Void)? = nil) {
        (self.files, self.typeBackground) = (files, typeBackground)
        (self.start, self.refreshApps, self.improveHebrew, self.fix) = (start, refreshApps, improveHebrew, fix)
        self.startMicrophoneOnly = startMicrophoneOnly
    }
}

public struct PreCallView: View {
    let model: PreCall
    @Binding var setup: CallSetup
    let actions: PreCallActions
    @State private var showsDetails: Bool
    /// Only once a host filled them in: the user can write names in the background. Stays while they are edited, also when empty.
    @State private var showsParticipants: Bool
    @State private var isOnCredit = false
    @State private var isPicking = false
    @Environment(\.layoutDirection) private var layoutDirection

    public init(_ model: PreCall, setup: Binding<CallSetup>, actions: PreCallActions) {
        (self.model, self._setup, self.actions) = (model, setup, actions)
        let filled = setup.wrappedValue
        self._showsParticipants = State(initialValue: !filled.participants.isEmpty)
        self._showsDetails = State(initialValue: !filled.participants.isEmpty || !filled.background.isEmpty)
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header.padding(.bottom, 4)
                ForEach(problems, id: \.self) { ProblemBanner($0, onFix: actions.fix, onMicrophoneOnly: canStartMicrophoneOnly ? actions.startMicrophoneOnly : nil) }
                form
                VStack(spacing: 10) {
                    startButton
                    sourceMenu
                }
                if Brand.current.name != Self.ownName { credit }
            }
            .frame(maxWidth: 480)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .background(Theme.window)
        .modifier(TakesFiles(actions: actions.files, isPicking: $isPicking))
        .tint(Theme.accent)
    }

    private var header: some View {
        VStack(spacing: 0) {
            MarkTile()
            Text("Leave the notes to me")
                .font(.system(size: 22, weight: .semibold)).tracking(-0.4)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 14)
        }
    }

    private static let ownName = "Baruch"

    /// In another app only. Its mark keeps its own teal there.
    private var credit: some View {
        Link(destination: URL(string: "https://github.com/nelashvili/baruch")!) {
            HStack(spacing: 5) {
                BaruchGlyph().frame(width: 12, height: 12)
                Text("Powered by \(Self.ownName)").font(.system(size: 11)).foregroundStyle(Theme.muted).underline(isOnCredit)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { isOnCredit = $0 }
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let windows = selectedApp?.windows, !windows.isEmpty {
                row("Window") {
                    Picker("Window", selection: $setup.windowID) {
                        Text("Whichever is in front").tag(String?.none)
                        ForEach(windows) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 270, alignment: .trailing)
                }
                Divider().overlay(Theme.border)
            }
            row("Notes and answers", detail: assistantDetail) {
                Picker("Notes and answers", selection: $setup.provider) {
                    ForEach(AssistantProvider.available) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .disabled(model.isStarting || model.isWaiting)
            }
            if setup.provider == .host, let detail = Brand.current.proactiveDetail {
                Text(verbatim: detail)
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            if setup.provider == .copilot {
                Text("On Free, Pro and Pro+ plans, GitHub may use what is sent to train its models, unless you turn that off in [GitHub’s Copilot settings](https://github.com/settings/copilot).")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            Divider().overlay(Theme.border)
            row("Language") {
                if setup.language == .hebrew && !model.hebrewModelReady {
                    Button("Improve Hebrew…", action: actions.improveHebrew)
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                        .help("Download a more accurate Hebrew model")
                }
                if model.languages.count > 3 {
                    Picker("Language", selection: $setup.language) { ForEach(model.languages) { Text($0.label).tag($0) } }.labelsHidden()
                } else {
                    PillTabs(title: "Language", options: model.languages.map { ($0.label, $0) }, selection: $setup.language)
                }
            }
            // Below the row, or it would leave the choices too little room.
            if model.languages.contains(.hebrew), LanguageSetting.own.contains(setup.language) {
                Text("What notes are written in. Suggested answers follow the language spoken, English or Hebrew.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            Divider().overlay(Theme.border)
            Button { showsDetails.toggle() } label: {
                row("Your name and background") {
                    Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showsDetails ? (layoutDirection == .leftToRight ? 90 : -90) : 0)).accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Optional. Helps \(Brand.current.name) suggest better answers.")
            .accessibilityLabel("Your name and background").accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
            if showsDetails {
                Divider().overlay(Theme.border)
                row("Your name") { field("Your name", prompt: "So \(Brand.current.name) knows when they ask you", text: $setup.userName) }
                Divider().overlay(Theme.border)
                if showsParticipants {
                    row("Also on the call") { field("Also on the call", prompt: "Names, separated by commas", text: $setup.participants) }
                    Divider().overlay(Theme.border)
                }
                background
            }
            if let files = actions.files {
                Divider().overlay(Theme.border)
                row("Files", detail: Text("\(Brand.current.name) looks in them when the talk needs it.")) {
                    Button("Add…") { isPicking = true }.buttonStyle(PillButtonStyle()).accessibilityLabel("Add files…")
                        .help("PDF, Word, RTF, Markdown or text. You can also drop files here, or write their path in the background notes.")
                }
                if !model.files.isEmpty {
                    VStack(spacing: 8) { ForEach(model.files) { FileRow(file: $0, remove: files.remove) } }
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
        }
        .card()
        .tint(Theme.text)
        .disabled(model.isStarting)
        // A host can fill these in once the form is up.
        .onChange(of: setup.participants.isEmpty && setup.background.isEmpty) { if !$1 { showsDetails = true } }
        .onChange(of: setup.participants.isEmpty) { if !$1 { showsParticipants = true } }
    }

    private var assistantDetail: Text {
        if setup.provider == .host, let detail = Brand.current.assistantDetail { return Text(verbatim: detail) }
        return Text("\(setup.provider.label) gets the live transcript.")
    }

    private var sourceName: String {
        if setup.microphoneOnly { return String(localized: "Microphone only") }
        return selectedApp?.name ?? (setup.appID == nil ? String(localized: "Automatic") : String(localized: "Your choice"))
    }

    private var appReason: String {
        if setup.microphoneOnly { return String(localized: "People in this room") }
        if model.problems.contains(.screenRecordingPermission) { return String(localized: "Needs the permission above") }
        if setup.appID != nil { return selectedApp == nil ? String(localized: "No open window found") : String(localized: "Your choice") }
        return switch selectedApp == nil ? nil : model.automaticApp?.reason {
        case .microphone: String(localized: "Using the mic now")
        case .sound: String(localized: "Playing sound now")
        case .lastTime: String(localized: "No call heard yet")
        case nil: String(localized: "Finds your call when it starts")
        }
    }

    private func row(_ label: LocalizedStringKey, detail: Text? = nil, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize().accessibilityHidden(true)
                if let detail { detail.font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, detail == nil ? 0 : 8)
            Spacer(minLength: 12)
            content()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }

    private var background: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Background notes").font(.system(size: 13)).foregroundStyle(Theme.text).accessibilityHidden(true)
            TextEditor(text: Binding { setup.background } set: { text in
                if let type = actions.typeBackground { type(text) } else { setup.background = text }
            })
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .directed(by: setup.background)
                .frame(height: 68)
                .overlay(alignment: .topLeading) {
                    if setup.background.isEmpty {
                        Text(actions.files == nil ? "Who's on the call, what it's about, numbers you may need…" : "Who's on the call, what it's about, numbers you may need, the path of a file…")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted)
                            .padding(.leading, 5)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Background notes, optional")
                .padding(.horizontal, 6).padding(.vertical, 8)
                .background(Theme.fill, in: .rect(cornerRadius: Theme.innerRadius, style: .continuous))
            ForEach(Array(model.typedFiles.enumerated()), id: \.offset) { _, file in
                Label {
                    Text(file.problem.map { "\(file.name): \($0)" } ?? String(localized: "Added \(file.name)")).fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: file.problem == nil ? "checkmark" : "exclamationmark.triangle") }
                    .font(.system(size: 11)).foregroundStyle(file.problem == nil ? Theme.brandText : Theme.redText)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func field(_ label: LocalizedStringKey, prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField(label, text: text, prompt: Text(prompt).foregroundStyle(Theme.muted), axis: .vertical).lineLimit(1...4)
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text)
            .multilineTextAlignment(.trailing).padding(.vertical, 10)
            .accessibilityLabel(label)
    }

    // MARK: Start

    private var startButton: some View {
        Button(action: actions.start) {
            HStack(spacing: 8) {
                if model.isStarting || model.isWaiting { ProgressView().controlSize(.small).environment(\.colorScheme, .dark).accessibilityHidden(true) }
                Text(model.isStarting ? "Getting ready…" : model.isWaiting ? "Waiting for your call. Click to cancel" : hasClaude ? "Start listening" : "Start transcript only")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle(kind: .primary, large: true))
        .keyboardShortcut(.defaultAction)
        .disabled(!canStart)
        .accessibilityHint(Text(verbatim: "\(sourceName). \(appReason)"))
    }

    /// Which app is heard. Nearly always found by itself, so it stays out of the form, but in sight: the wrong one records nothing useful.
    private var sourceMenu: some View {
        Menu {
            Picker("Meeting app", selection: source) {
                Text("Automatic").tag(Source.automatic)
                Label("Microphone only", systemImage: "mic").labelStyle(.titleAndIcon).tag(Source.microphone)
                Divider()
                ForEach(model.apps) { app in
                    Label { Text(app.name) } icon: { app.icon.map { Image(nsImage: $0.resized(to: 16)) } }
                        .labelStyle(.titleAndIcon)
                        .tag(Source.app(app.id))
                }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Refresh This List", action: actions.refreshApps)
        } label: {
            // Inside the menu, so it stays the same menu when another app is found while it is open.
            ViewThatFits(in: .horizontal) {
                sourceLabel(withReason: true)
                sourceLabel(withReason: false)
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PillButtonStyle())
        .disabled(model.isStarting)
        .help("Choose the app your call is in")
        .accessibilityLabel("Meeting app").accessibilityValue(Text(verbatim: "\(sourceName). \(appReason)"))
    }

    private func sourceLabel(withReason: Bool) -> some View {
        Label {
            Text("\(Text(verbatim: sourceName)) \(Text(verbatim: withReason ? "· \(appReason)" : "").foregroundStyle(Theme.muted)) \(Text(Image(systemName: "chevron.up.chevron.down")).foregroundStyle(Theme.muted))")
                .truncationMode(.middle)
        } icon: {
            if setup.microphoneOnly { Image(systemName: "mic") } else { selectedApp?.icon.map { Image(nsImage: $0.resized(to: 16)) } }
        }
            .labelStyle(.titleAndIcon)
    }

    private var selectedApp: MeetingApp? { setup.microphoneOnly ? nil : model.apps.first { $0.id == setup.appID ?? model.automaticApp?.id } }
    private var hasClaude: Bool {
        switch model.account {
        case .notInstalled, .notLoggedIn, .unavailable: false
        case .checking, .signedIn: true
        }
    }
    private var canStart: Bool {
        canStartMicrophoneOnly && !problems.contains(.screenRecordingPermission)
    }
    private var canStartMicrophoneOnly: Bool { !model.isStarting && !model.problems.contains(.microphonePermission) }

    /// The microphone alone needs no permission to record apps.
    private var problems: [Problem] { setup.microphoneOnly ? model.problems.filter { $0 != .screenRecordingPermission } : model.problems }

    private enum Source: Hashable { case automatic, microphone, app(MeetingApp.ID) }

    /// A window belongs to its app, so changing the app clears it.
    private var source: Binding<Source> {
        Binding { setup.microphoneOnly ? .microphone : setup.appID.map(Source.app) ?? .automatic } set: {
            setup.microphoneOnly = $0 == .microphone
            setup.appID = if case .app(let id) = $0 { id } else { nil }
            setup.windowID = nil
        }
    }
}

struct AppIcon: View {
    let app: MeetingApp
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = app.icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "video.fill").font(.system(size: size * 0.42)).foregroundStyle(Theme.brandText)
                    .frame(width: size, height: size)
                    .background(Theme.brandTint, in: .rect(cornerRadius: size / 4, style: .continuous))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private extension NSImage {
    /// Menus draw images at their own size.
    func resized(to side: CGFloat) -> NSImage {
        let copy = self.copy() as! NSImage
        copy.size = NSSize(width: side, height: side)
        return copy
    }
}
