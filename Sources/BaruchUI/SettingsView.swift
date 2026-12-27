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
                    Divider().overlay(Theme.border)
                    row("Search the web too", detail: Text("The search words go to your AI provider and a search service."), isOn: $setup.searchesWeb)
                        .disabled(!setup.looksThingsUp)
                }
                if offersClaudeTranslation {
                    Divider().overlay(Theme.border)
                    row("Translate with Claude", detail: Text("Better with idioms and jargon. The lines and questions to translate go to Claude during the call. Otherwise macOS translates, on this Mac."), isOn: $setup.translatesWithAssistant)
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
    }

    private var proactiveDetail: Text {
        if setup.provider == .host, let detail = Brand.current.proactiveDetail { return Text("\(Text("Suggests answers when someone asks you a question.")) \(Text(verbatim: detail))") }
        return setup.provider == .claude && setup.looksThingsUp ? Text("Suggests answers when someone asks you a question, and prepares a short briefing as a call starts.")
            : Text("Suggests answers when someone asks you a question.")
    }

    /// Nil for a host's AI, which looks nothing up.
    private var lookupDetail: Text? {
        switch setup.provider {
        case .host: nil
        case .claude: Text("Finds facts as people talk, also without a question: in your calendar, email, chat, files and past calls. Read-only.")
        case .agy: Text("Finds facts as people talk. Antigravity CLI looks only on the web.")
        case .codex, .copilot: Text("Finds facts as people talk. Works with Claude Code or Antigravity CLI, not with \(setup.provider.label).")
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
