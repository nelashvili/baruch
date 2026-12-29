import SwiftUI

extension EnvironmentValues {
    /// Opens the host's settings, where its AI is set up. Nil offers no button for it.
    @Entry public var openAssistantSettings: (@MainActor () -> Void)?
}

/// Says what is wrong, what still works, and how to fix it.
public struct ProblemBanner: View {
    @Environment(\.openAssistantSettings) private var openSettings
    @AppStorage("provider") private var storedProvider = ""
    @AppStorage("useCodex") private var useCodex = false
    private var provider: AssistantProvider {
        .picked(stored: storedProvider, useCodex: useCodex)
    }
    let problem: Problem
    var compact = false
    /// After the call there is nothing left to transcribe.
    var callEnded = false
    /// The host writes these notes, whatever AI is picked for calls.
    private var isHosts = false
    let onFix: @MainActor (Problem) -> Void
    /// Goes on without the meeting's sound. Nil hides the button.
    private var onMicrophoneOnly: (@MainActor () -> Void)?

    /// `onFix` should open the right System Settings page for permissions, and check again for everything else.
    public init(_ problem: Problem, compact: Bool = false, onFix: @escaping @MainActor (Problem) -> Void) {
        (self.problem, self.compact, self.onFix) = (problem, compact, onFix)
    }

    /// Before a call. `onMicrophoneOnly` is offered when only the meeting's sound is refused.
    init(_ problem: Problem, onFix: @escaping @MainActor (Problem) -> Void, onMicrophoneOnly: (@MainActor () -> Void)?) {
        self.init(problem, onFix: onFix)
        if problem == .screenRecordingPermission { self.onMicrophoneOnly = onMicrophoneOnly }
    }

    init(afterCall problem: Problem, isHosts: Bool = false, onFix: @escaping @MainActor (Problem) -> Void) {
        self.init(problem, onFix: onFix)
        (callEnded, self.isHosts) = (true, isHosts)
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(foreground)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: compact ? 2 : 6) {
                Text(title).font(.system(size: compact ? 12 : 13, weight: .semibold)).foregroundStyle(foreground)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.body)
                    .fixedSize(horizontal: false, vertical: true)
                if let command, !compact { CommandRow(command: command).padding(.top, 2) }
                if onMicrophoneOnly != nil {
                    Text("Or go on without it: the microphone alone hears you and the people in this room.")
                        .font(.system(size: 12)).foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true)
                }
                if !compact && (fix != nil || onMicrophoneOnly != nil) || settings != nil || pointsToModels {
                    HStack(spacing: 8) {
                        if let settings { Button("Open Settings", action: settings).buttonStyle(PillButtonStyle()) }
                        if pointsToModels { SettingsLink { Text("Open Settings") }.buttonStyle(PillButtonStyle()) }
                        if let fix { Button(fix) { onFix(problem) }.buttonStyle(PillButtonStyle()) }
                        if let onMicrophoneOnly { Button("Start with the microphone only", action: onMicrophoneOnly).buttonStyle(PillButtonStyle()) }
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fix, compact, settings == nil { Button(fix) { onFix(problem) }.buttonStyle(PillButtonStyle()) }
        }
        .padding(compact ? 10 : 14)
        .background(isWarning ? Theme.amberTint : Theme.redTint, in: shape)
        .overlay(shape.strokeBorder(isWarning ? Theme.amberBorder : Theme.redBorder))
        .accessibilityElement(children: .contain)
    }

    /// The way to set up or change the host's AI.
    private var settings: (@MainActor () -> Void)? {
        guard provider == .host || isHosts else { return nil }
        return switch problem {
        case .claudeNotInstalled, .claudeNotLoggedIn, .notesFailed: openSettings
        case .other where callEnded: openSettings
        default: nil
        }
    }

    /// Settings has the model that Claude writes with.
    private var pointsToModels: Bool {
        guard provider == .claude, !isHosts, ScreenPrivacy.shared.isInSettings, case .usageLimit(_, let limit) = problem else { return false }
        return limit != .spending
    }

    private var shape: RoundedRectangle { .init(cornerRadius: compact ? Theme.innerRadius : Theme.cardRadius, style: .continuous) }
    private var foreground: Color { isWarning ? Theme.amberText : Theme.redText }
    private var isWarning: Bool {
        switch problem {
        case .usageLimit, .paused, .transcriptOnly, .noSound, .noMicrophone: true
        default: false
        }
    }
    private var icon: String {
        switch problem {
        case .usageLimit: "clock.badge.exclamationmark"
        case .paused: "pause.circle.fill"
        case .transcriptOnly: "text.alignleft"
        case .noSound: "speaker.slash.fill"
        case .noMicrophone: "mic.slash.fill"
        default: "exclamationmark.triangle.fill"
        }
    }

    private var title: String {
        switch problem {
        case .microphonePermission: String(localized: "\(Brand.current.name) can't use the microphone")
        case .screenRecordingPermission: String(localized: "\(Brand.current.name) can't hear the meeting")
        case .claudeNotInstalled where provider == .host, .claudeNotLoggedIn where provider == .host: String(localized: "\(provider.label) isn't set up")
        case .claudeNotInstalled: String(localized: "\(provider.label) isn't installed")
        case .claudeNotLoggedIn: String(localized: "\(provider.label) isn't logged in")
        case .usageLimit(_, .fiveHour): String(localized: "\(aiName)'s five-hour limit is reached")
        case .usageLimit(_, .weekly): String(localized: "\(aiName)'s weekly limit is reached")
        case .usageLimit(_, .model(let model)): String(localized: "\(aiName)'s limit for \(model) is reached")
        case .usageLimit(_, .spending): String(localized: "\(aiName)'s spending limit is reached")
        case .usageLimit: String(localized: "Assistant usage limit reached")
        case .paused(_, onlyLookups: true): String(localized: "Lookups are paused")
        case .paused: String(localized: "Answers and notes are paused")
        case .transcriptOnly: String(localized: "Only a transcript during the call")
        case .noSound(let app): String(localized: "No sound from \(app) yet")
        case .noMicrophone: String(localized: "No microphone")
        case .notesFailed where !callEnded: String(localized: "The notes couldn't be updated")
        case .notesFailed: String(localized: "The notes couldn't be written")
        case .other where callEnded: String(localized: "The notes couldn't be written")
        case .failure(let title, _): title
        case .other: String(localized: "Something went wrong")
        }
    }

    private var message: String {
        let name = Brand.current.name, listed = Brand.current.permissionName ?? name
        switch problem {
        case .microphonePermission:
            return String(localized: "Without it, your side of the call is missing. Turn on \(listed) under Microphone in System Settings.")
        case .screenRecordingPermission:
            return String(localized: "Meeting sound comes through Screen & System Audio Recording. Turn on \(listed) there, then reopen the app.")
        case .claudeNotInstalled where provider == .host, .claudeNotLoggedIn where provider == .host:
            if callEnded { return String(localized: "To write the notes, choose an AI in \(name)'s settings.") }
            return compact ? String(localized: "Still transcribing. For notes, choose an AI in \(name)'s settings.")
                : String(localized: "You can still get a transcript. For notes and answers, choose an AI in \(name)'s settings.")
        case .claudeNotInstalled where provider == .codex:
            return String(localized: "Install Codex CLI, then run “codex login” in Terminal to enable notes and answers.")
        case .claudeNotLoggedIn where provider == .codex:
            return String(localized: "Run “codex login” in Terminal to enable notes and answers.")
        case .claudeNotInstalled where provider == .agy:
            return String(localized: "Install Antigravity CLI, then run “agy login” in Terminal to enable notes and answers.")
        case .claudeNotLoggedIn where provider == .agy:
            return String(localized: "Run “agy login” in Terminal to enable notes and answers.")
        case .claudeNotInstalled where provider == .copilot:
            return String(localized: "Install GitHub Copilot CLI, then run “copilot login” in Terminal to enable notes and answers.")
        case .claudeNotLoggedIn where provider == .copilot:
            return String(localized: "Run “copilot login” in Terminal to enable notes and answers.")
        case .claudeNotInstalled where callEnded: return String(localized: "To write the notes, install \(provider.label) by pasting this in Terminal:")
        case .claudeNotLoggedIn where callEnded: return String(localized: "To write the notes, paste this in Terminal and log in:")
        case .claudeNotInstalled:
            return compact ? String(localized: "Still transcribing. Notes and answers need \(provider.label), which isn't installed.")
                : String(localized: "You can still get a transcript. Notes and answers need \(provider.label); paste this in Terminal:")
        case .claudeNotLoggedIn:
            return compact ? String(localized: "Still transcribing. For notes, run “claude auth login” in Terminal.")
                : String(localized: "You can still get a transcript. For notes and answers, paste this in Terminal and log in:")
        case .usageLimit(let resets, let limit):
            return [says(limit), waits(until: resets, limit), pointsToModels ? models(limit) : nil].compactMap { $0 }.joined(separator: " ")
        case .paused(let why, onlyLookups: true):
            return String(localized: "\(sentence(why)) Nothing is looked up by itself until it works again, which \(name) tries less and less often. “Look it up” still tries at once.")
        case .paused(let why, _):
            return String(localized: "Still transcribing. \(sentence(why)) \(name) tries again by itself, less and less often, and the notes catch up once it works. What you ask for is tried at once.")
        case .transcriptOnly(let reason): return reason
        case .noSound: return String(localized: "If someone is talking, check that the call or its browser tab isn't muted.")
        case .noMicrophone: return String(localized: "Connect one, and \(name) goes on listening.")
        case .notesFailed(let text), .failure(_, let text), .other(let text): return text
        }
    }

    /// The plan is Claude's, not the command's.
    private var aiName: String { provider == .claude ? "Claude" : provider.label }

    /// Claude's own words, when nothing better is known.
    /// What a program says often has no full stop, and more follows here.
    private func sentence(_ text: String) -> String { text.last.map { ".!?…".contains($0) } == false ? text + "." : text }

    private func says(_ limit: PlanLimit) -> String? {
        guard case .unknown(let words?) = limit else { return nil }
        return String(localized: "\(aiName) says: “\(words)”.")
    }

    private func waits(until resets: Date?, _ limit: PlanLimit) -> String {
        guard let resets, resets > Date() else {
            return callEnded ? String(localized: "The notes can be written when it resets.")
                : String(localized: "Still transcribing. Answers, notes and lookups are paused and tried again now and then, and the notes catch up. What you ask for is still tried.")
        }
        // A weekly limit may take days.
        let time = resets.formatted(date: Calendar.current.isDateInToday(resets) ? .omitted : .abbreviated, time: .shortened)
        if callEnded { return String(localized: "The notes can be written after \(time).") }
        if case .model(let model) = limit { return String(localized: "Still transcribing. What needs \(model) is paused until \(time), and the notes catch up then. What you ask for is still tried.") }
        return String(localized: "Still transcribing. Answers, notes and lookups are paused until \(time), and the notes catch up then. What you ask for is still tried.")
    }

    /// The other limits hold for all models, so there a smaller one only helps from then on.
    private func models(_ limit: PlanLimit) -> String {
        if case .model = limit, callEnded { return String(localized: "Another model may still work: choose one in Settings, then click Write the notes now.") }
        if case .model = limit { return String(localized: "Another model may still work: choose one in Settings for the next call.") }
        return String(localized: "A smaller model, chosen in Settings, uses less of your plan.")
    }

    private var command: String? {
        switch (problem, provider) {
        case (.claudeNotInstalled, .claude): "curl -fsSL https://claude.ai/install.sh | bash"
        case (.claudeNotInstalled, .codex): "brew install --cask codex"
        case (.claudeNotInstalled, .agy): "curl -fsSL https://antigravity.google/cli/install.sh | bash"
        case (.claudeNotInstalled, .copilot): "npm install -g @github/copilot"
        case (.claudeNotLoggedIn, .claude): "claude auth login"
        case (.claudeNotLoggedIn, .codex): "codex login"
        case (.claudeNotLoggedIn, .agy): "agy login"
        case (.claudeNotLoggedIn, .copilot): "copilot login"
        default: nil
        }
    }

    private var fix: LocalizedStringKey? {
        switch problem {
        case .microphonePermission, .screenRecordingPermission: "Open System Settings"
        case .claudeNotInstalled, .claudeNotLoggedIn: "Check again"
        case .usageLimit, .paused, .transcriptOnly, .noSound, .noMicrophone, .notesFailed, .failure, .other: nil
        }
    }
}
