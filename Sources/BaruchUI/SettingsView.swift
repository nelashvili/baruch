import SwiftUI

/// What holds for every call. The switches in the window during a call change that call only.
public struct SettingsView: View {
    @Binding var setup: CallSetup
    /// The call going on keeps the AI it began with, whatever is picked for the next.
    let callUsesClaude: Bool
    @Bindable private var privacy = ScreenPrivacy.shared

    public init(setup: Binding<CallSetup>, callUsesClaude: Bool = false) {
        _setup = setup
        self.callUsesClaude = callUsesClaude
    }

    var offersClaudeTranslation: Bool { setup.provider == .claude || callUsesClaude }

    /// The other providers have no way into the user's accounts, and picking one turns it off.
    var offersUnlocking: Bool { setup.provider == .claude }
    /// Whose work the switches are about: during a call, that of the AI it began with.
    private var provider: AssistantProvider { callUsesClaude ? .claude : setup.provider }
    var offersWeb: Bool { [.claude, .agy].contains(provider) }
    @State private var asksToUnlock = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                if privacy.isStarted {  // Otherwise nothing is hidden, whatever the choice.
                    row("Hide from screen sharing", detail: Text("Also from recordings and screenshots. The menu bar icon still shows."), isOn: Binding { !privacy.isShown } set: { privacy.isShown = !$0 })
                    Divider().overlay(Theme.border)
                }
                row("Proactive mode", detail: proactiveDetail, isOn: $setup.isProactive)
                if let lookupDetail {
                    Divider().overlay(Theme.border)
                    row("Look things up", detail: lookupDetail, isOn: $setup.looksThingsUp)
                    if offersWeb {
                        Divider().overlay(Theme.border)
                        row("Search the web too", detail: Text("The search words go to your AI provider and a search service."), isOn: $setup.searchesWeb)
                            .disabled(!setup.looksThingsUp)
                    }
                }
                if offersClaudeTranslation {
                    Divider().overlay(Theme.border)
                    row("Translate with Claude", detail: Text("Better with idioms and jargon. The lines and questions to translate go to Claude during the call. Otherwise macOS translates, on this Mac."), isOn: $setup.translatesWithAssistant)
                }
                if offersUnlocking {
                    Divider().overlay(Theme.border)
                    row("No guardrails for Claude", detail: Text("Lets Claude use every tool of your connected accounts, not only those that read. Only its instructions then tell it not to send or change anything, and a message or file it reads could trick it."),
                        isOn: Binding { setup.isClaudeUnlocked } set: { if $0 { asksToUnlock = true } else { setup.isClaudeUnlocked = false } })
                }
            }
            .card()
            Text("Changes in the call window are for that call only.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
        }
        .padding(20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)  // Or the window doesn't grow back when a text gets longer again.
        .background(Theme.window)
        .tint(Theme.accent)
        .alert("Let Claude use every tool of your accounts?", isPresented: $asksToUnlock) {
            Button("Turn Off Guardrails", role: .destructive) { setup.isClaudeUnlocked = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("An email, message or file that Claude reads could trick it into sending, changing or deleting something. Nothing would stop it, and you wouldn't be asked.")
        }
    }

    private var proactiveDetail: Text {
        if setup.provider == .host, let detail = Brand.current.proactiveDetail { return Text("\(suggests) \(Text(verbatim: detail))") }
        return provider == .claude && setup.looksThingsUp ? Text("Suggests answers, keeps a summary as people talk, and prepares a short briefing as a call starts. Off, only the transcript goes on, and the notes come after the call.")
            : suggests
    }

    private var suggests: Text { Text("Suggests answers and keeps a summary as people talk. Off, only the transcript goes on, and the notes come after the call.") }

    /// Nil for a host's AI, which looks nothing up.
    private var lookupDetail: Text? {
        switch provider {
        case .host: nil
        case .claude where !setup.isProactive, .agy where !setup.isProactive: Text("Only when you ask, with Look it up, because Proactive mode is off.")
        case .claude where setup.isClaudeUnlocked: Text("Finds facts as people talk, also without a question: in your calendar, email, chat, files and past calls.")
        case .claude: Text("Finds facts as people talk, also without a question: in your calendar, email, chat, files and past calls. Read-only.")
        case .agy: Text("Finds facts as people talk. Antigravity CLI looks only on the web.")
        case .codex, .copilot: Text("Finds facts as people talk. Works with Claude Code or Antigravity CLI, not with \(provider.label).")
        }
    }

    private func row(_ label: LocalizedStringKey, detail: Text, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 13)).foregroundStyle(Theme.text)
                detail.font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(PillSwitchStyle())
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 46)
    }
}
