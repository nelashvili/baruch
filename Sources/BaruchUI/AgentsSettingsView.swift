import AppKit
import SwiftUI

extension EnvironmentValues {
    /// The user lets their own AI agents read private calls, so no text may promise that nothing said leaves the Mac.
    @Entry public var agentsReadPrivateCalls = false
}

/// An AI agent on this Mac, and whether it can read the saved calls.
public struct ConnectedAgent: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case off, connected, changing
        /// Turned off in the agent's own settings.
        case disabled
        /// It looks for them in a copy of Baruch that isn't this one.
        case elsewhere
        case failed(String)
    }
    public var id: AssistantProvider
    public var state: State
    public init(id: AssistantProvider, state: State) { (self.id, self.state) = (id, state) }
}

/// Lets the user's own AI agents read saved calls. Below `SettingsView`.
public struct AgentsSettingsView: View {
    let agents: [ConnectedAgent]
    @Binding var readsPrivateCalls: Bool
    /// The settings to paste into any other agent.
    let settingsForOthers: String
    let details: URL
    let connect: @MainActor (AssistantProvider) -> Void
    let disconnect: @MainActor (AssistantProvider) -> Void
    @State private var asksAboutPrivate = false
    @State private var isCopied = false

    public init(agents: [ConnectedAgent], readsPrivateCalls: Binding<Bool>, settingsForOthers: String, details: URL,
                connect: @escaping @MainActor (AssistantProvider) -> Void, disconnect: @escaping @MainActor (AssistantProvider) -> Void) {
        (self.agents, _readsPrivateCalls, self.settingsForOthers, self.details, self.connect, self.disconnect) = (agents, readsPrivateCalls, settingsForOthers, details, connect, disconnect)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Connect your AI agents").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Text("They can then search and read your saved calls, but not change them. What an agent reads goes to its AI provider. [More about this](\(details.absoluteString))")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            VStack(spacing: 0) {
                ForEach(agents) { agent in
                    row(Text(verbatim: agent.id.label), detail(agent.state), isProblem: isProblem(agent.state)) { button(agent) }
                    Divider().overlay(Theme.border)
                }
                row(Text("Other agents"), Text("For Cursor, Claude Desktop and others: paste this into their MCP settings.")) {
                    Button(isCopied ? "Copied" : "Copy Setup") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(settingsForOthers, forType: .string)
                        isCopied = true
                    }
                    .buttonStyle(PillButtonStyle())
                }
                Divider().overlay(Theme.border)
                Toggle(isOn: Binding { readsPrivateCalls } set: { if $0 { asksAboutPrivate = true } else { readsPrivateCalls = false } }) {
                    text(Text("Let agents read private calls"), Text("Off, agents can't tell that there are any. This is for every connected agent, but never for Baruch's own requests."))
                }
                .toggleStyle(PillSwitchStyle())
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 46)
            }
            .card()
        }
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .tint(Theme.accent)
        .task(id: isCopied) {
            guard isCopied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            isCopied = false
        }
        .alert("Let agents read private calls?", isPresented: $asksAboutPrivate) {
            Button("Let Them Read", role: .destructive) { readsPrivateCalls = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every agent you connected can then find and read them, and what it reads goes to its AI provider. Turning this off later doesn't take that back.")
        }
    }

    private func detail(_ state: ConnectedAgent.State) -> Text {
        switch state {
        case .off: Text("Not connected")
        case .connected: Text("Connected. Sessions you start from now on can read your calls.")
        case .changing: Text("One moment…")
        case .elsewhere: Text("Connected to another copy of \(Brand.name), or to where this one was before.")
        case .disabled: Text("Turned off in its own settings.")
        case .failed(let why): Text("That didn't work: \(why)")
        }
    }

    private func isProblem(_ state: ConnectedAgent.State) -> Bool {
        switch state {
        case .elsewhere, .failed: true
        case .off, .connected, .changing, .disabled: false
        }
    }

    @ViewBuilder private func button(_ agent: ConnectedAgent) -> some View {
        Group {
            if agent.state == .connected {
                Button("Disconnect") { disconnect(agent.id) }.accessibilityLabel(Text("Disconnect \(agent.id.label)"))
            } else {
                Button("Connect") { connect(agent.id) }.accessibilityLabel(Text("Connect \(agent.id.label)")).disabled(agent.state == .changing)
            }
        }
        .buttonStyle(PillButtonStyle())
    }

    private func row(_ title: Text, _ detail: Text, isProblem: Bool = false, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(spacing: 8) {
            text(title, detail, isProblem: isProblem)
            Spacer(minLength: 0)
            button()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 46)
    }

    private func text(_ title: Text, _ detail: Text, isProblem: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            title.font(.system(size: 13)).foregroundStyle(Theme.text)
            detail.font(.system(size: 11)).foregroundStyle(isProblem ? Theme.amberText : Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}
