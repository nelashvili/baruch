import SwiftUI

/// Content for `MenuBarExtra` with `.menuBarExtraStyle(.window)`.
public struct MenuBarView: View {
    @Environment(\.agentsReadPrivateCalls) private var agentsReadPrivate
    public struct Actions {
        var start, stop, openMain, quit: @MainActor () -> Void
        var pause, resume: (@MainActor () -> Void)?
        var open: @MainActor (PastCall.ID) -> Void
        var settings, update: (@MainActor () -> Void)?

        /// `start` takes notes for the detected app, or opens the new-call screen when there is none.
        /// Without `pause` and `resume` there is no Pause button. `update` restarts into a new version that is ready.
        public init(start: @escaping @MainActor () -> Void, stop: @escaping @MainActor () -> Void,
                    openMain: @escaping @MainActor () -> Void, quit: @escaping @MainActor () -> Void, open: @escaping @MainActor (PastCall.ID) -> Void,
                    pause: (@MainActor () -> Void)? = nil, resume: (@MainActor () -> Void)? = nil,
                    settings: (@MainActor () -> Void)? = nil, update: (@MainActor () -> Void)? = nil) {
            (self.settings, self.update) = (settings, update)
            (self.start, self.pause, self.resume, self.stop) = (start, pause, resume, stop)
            (self.openMain, self.quit, self.open) = (openMain, quit, open)
        }
    }

    let call: LiveCall?
    let detectedApp: MeetingApp?
    let recent: [PastCall]
    /// Private is picked for the next call.
    let isPrivate: Bool
    let actions: Actions

    public init(call: LiveCall?, detectedApp: MeetingApp?, recent: [PastCall], isPrivate: Bool = false, actions: Actions) {
        (self.call, self.detectedApp, self.recent, self.isPrivate, self.actions) = (call, detectedApp, recent, isPrivate, actions)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group { if let call { current(call) } else { idle } }.padding(12)
            if !recent.isEmpty {
                divider
                SectionLabel("Recent calls").padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 2)
                ForEach(recent.prefix(3)) { past in
                    Button { actions.open(past.id) } label: {
                        Text(past.title).lineLimit(1).writingDirection(strategy: .contentBased)
                        Spacer(minLength: 12)
                        Text(past.date, format: .dateTime.day().month(.abbreviated)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
            }
            divider.padding(.vertical, 6)
            VStack(spacing: 0) {
                if let update = actions.update { Button { update() } label: { Text("Restart to update"); Spacer() } }
                Button { actions.openMain() } label: { Text("Open \(Brand.name)"); Spacer(); shortcut("⌘O") }.keyboardShortcut("o")
                if let settings = actions.settings { Button { settings() } label: { Text("Settings…"); Spacer(); shortcut("⌘,") }.keyboardShortcut(",") }
                Button { actions.quit() } label: { Text("Quit \(Brand.name)"); Spacer(); shortcut("⌘Q") }.keyboardShortcut("q")
            }
            .padding(.horizontal, 6).padding(.bottom, 6)
        }
        .buttonStyle(MenuRowStyle())
        .frame(width: 320)
        .background(Theme.card)
        .tint(Theme.accent)
    }

    private var divider: some View { Divider().overlay(Theme.border) }
    private func shortcut(_ keys: String) -> some View { Text(verbatim: "\u{2066}\(keys)\u{2069}").foregroundStyle(Theme.muted).accessibilityHidden(true) }

    private func current(_ call: LiveCall) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ListeningIndicator(status: call.status)
                Spacer()
                ElapsedTime(clock: call.clock)
            }
            HStack(spacing: 6) {
                if call.isPrivate { Label("Private", systemImage: "lock.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.brandText).fixedSize() }
                Text(call.title).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            HStack(spacing: 6) {
                if call.status == .paused, let resume = actions.resume {
                    Button("Resume", systemImage: "play.fill", action: resume).buttonStyle(PillButtonStyle(kind: .primary))
                } else if let pause = actions.pause {
                    Button("Pause", systemImage: "pause.fill", action: pause).buttonStyle(PillButtonStyle())
                        .disabled(call.status != .listening)
                }
                Button("Stop", systemImage: "stop.fill", action: actions.stop).buttonStyle(PillButtonStyle())
                    .disabled(call.status == .preparing || call.status == .finishing)
                Spacer()
                Button("Show", action: actions.openMain).buttonStyle(PillButtonStyle(kind: .quiet))
            }
        }
        .padding(.horizontal, 4)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let detectedApp { AppIcon(app: detectedApp, size: 28) } else { MarkTile(size: 28) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(detectedApp.map { String(localized: "On a call in \($0.name)?") } ?? String(localized: "Not listening"))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(detectedApp == nil ? "Nothing is being recorded." : isPrivate ? (agentsReadPrivate ? "Private, but AI agents you connected can read it." : "Private: nothing said leaves this Mac.") : "It's using the microphone.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(action: actions.start) {
                Text(detectedApp == nil ? "New call…" : "Start listening").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(kind: detectedApp == nil ? .secondary : .primary))
        }
        .padding(.horizontal, 4)
    }
}

private struct MenuRowStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) { configuration.label }
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(hovering ? Theme.fill : .clear, in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}
