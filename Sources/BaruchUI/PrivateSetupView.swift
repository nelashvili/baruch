import SwiftUI

public struct PrivateSetupActions {
    var download, cancelDownload, useApple, delete, close: @MainActor () -> Void
    /// `useApple` is also how the user declines both where Apple's model isn't there. `delete` is asked about first.
    public init(download: @escaping @MainActor () -> Void, cancelDownload: @escaping @MainActor () -> Void, useApple: @escaping @MainActor () -> Void,
                delete: @escaping @MainActor () -> Void, close: @escaping @MainActor () -> Void) {
        (self.download, self.cancelDownload, self.useApple, self.delete, self.close) = (download, cancelDownload, useApple, delete, close)
    }
}

/// Asked the first time Private is picked; can be reopened from Settings.
public struct PrivateSetupView: View {
    @Environment(\.agentsReadPrivateCalls) private var agentsReadPrivate
    let model: PrivateSetup
    let actions: PrivateSetupActions

    public init(_ model: PrivateSetup, actions: PrivateSetupActions) { (self.model, self.actions) = (model, actions) }

    public var body: some View {
        VStack(spacing: 0) {
            MarkTile()
            Text(isReady ? "Private notes are ready" : "What should write your private notes?")
                .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)
            Text(isReady ? "Gemma 4 writes them on this Mac after each private call."
                 : agentsReadPrivate ? "A private call has a transcript, and a model on this Mac writes the notes after it. AI agents you connected can read both, because you allowed that in Settings."
                 : "A private call has a transcript, and a model on this Mac writes the notes after it. Nothing said goes to an AI company.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if !isReady {
                VStack(alignment: .leading, spacing: 0) {
                    if model.canDownload {
                        gemma
                        Divider().overlay(Theme.border)
                    } else if let problem = model.gemmaProblem {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: "Gemma 4").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                            detail(Text(verbatim: problem))
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        Divider().overlay(Theme.border)
                    }
                    apple
                }
                .card()
                .padding(.top, 20)
            }
            buttons.padding(.top, 20)
        }
        .padding(28)
        .frame(width: 440)
        .background(Theme.card)
        .tint(Theme.accent)
    }

    private var gemma: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: "Gemma 4").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Text("\(PrivateSetup.modelSize) download").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer()
                Chip(text: String(localized: "Recommended"), tone: .brand)
            }
            detail(Text("Made by Google, and runs on this Mac only. It also makes mistakes, so check what matters."))
            DownloadProgress(download: model.download, cancel: actions.cancelDownload)
        }
        .padding(14)
    }

    private var apple: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apple's built-in model").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
            detail(model.appleProblem.map { Text("\($0) Without a model there is only the transcript.") }
                   ?? Text("Nothing to download, but Gemma 4 is more reliable. This one gets more dates and tasks wrong, and may note something as decided that wasn't. Its notes come with a warning."))
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ text: Text) -> some View {
        text.font(.system(size: 12)).foregroundStyle(Theme.body).fixedSize(horizontal: false, vertical: true)
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            if isReady {
                wide("Done", kind: .primary, action: actions.close).keyboardShortcut(.defaultAction)
            } else if case .running = model.download {
                wide("Continue in the background", kind: .primary, action: actions.close).keyboardShortcut(.defaultAction)
                note("You can start private calls now. Their notes follow when the model is here.")
            } else {
                if model.canDownload { wide(isFailed ? "Try again" : "Download Gemma 4", kind: .primary, action: actions.download).keyboardShortcut(.defaultAction) }
                wide(model.appleProblem == nil ? "Use Apple's model" : "Only the transcript", kind: .secondary, action: actions.useApple).keyboardShortcut(.cancelAction)
                note("You can change this later in Settings.")
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.top, 4)
    }

    private func wide(_ title: LocalizedStringKey, kind: PillButtonStyle.Kind, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(PillButtonStyle(kind: kind, large: true))
    }

    private var isReady: Bool { model.canDownload && model.download == .done }
    private var isFailed: Bool { if case .failed = model.download { true } else { false } }
}

/// How far the model is, or why it isn't there.
private struct DownloadProgress: View {
    let download: HebrewSetup.Download
    let cancel: @MainActor () -> Void

    var body: some View {
        switch download {
        case .running(let progress):
            HStack(spacing: 10) {
                ProgressView(value: progress).progressViewStyle(PillProgressStyle()).accessibilityLabel("Downloading Gemma 4")
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(width: 34, alignment: .trailing)
                Button("Cancel download", systemImage: "xmark", action: cancel)
                    .buttonStyle(IconButtonStyle()).help("Cancel download")
            }
        case .failed(let reason):
            Text(reason).font(.system(size: 12)).foregroundStyle(Theme.redText).fixedSize(horizontal: false, vertical: true)
        case .notStarted, .done: EmptyView()
        }
    }
}

/// The model for private notes, in Settings.
public struct PrivateSettingsView: View {
    let model: PrivateSetup
    let actions: PrivateSetupActions
    @State private var asksToDelete = false

    public init(_ model: PrivateSetup, actions: PrivateSetupActions) { (self.model, self.actions) = (model, actions) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Notes of private calls").font(.system(size: 13)).foregroundStyle(Theme.text)
                    Text(verbatim: model.status).font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if model.canDownload {
                        switch model.download {
                        case .notStarted: Button("Download Gemma 4", action: actions.download)
                        case .failed: Button("Try again", action: actions.download)
                        // The same as asking for the download, which is over at once.
                        case .done where model.canSwitchToGemma: Button("Use Gemma 4", action: actions.download)
                        case .running, .done: EmptyView()
                        }
                    }
                    if canDelete { Button("Delete model…") { asksToDelete = true } }
                }
                .buttonStyle(PillButtonStyle())
            }
            if case .running = model.download { DownloadProgress(download: model.download, cancel: actions.cancelDownload) }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 46)
        .card()
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .tint(Theme.accent)
        .alert("Delete Gemma 4 from this Mac?", isPresented: $asksToDelete) {
            Button("Delete Model", role: .destructive, action: actions.delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            model.appleProblem == nil ? Text("This frees \(size). Apple's model writes the notes of private calls then, and they are less reliable. Your calls stay.")
                : Text("This frees \(size). Private calls have only a transcript then. Your calls stay.")
        }
    }

    private var size: String { model.sizeOnDisk.formatted(.byteCount(style: .file)) }
    private var canDelete: Bool {
        if case .running = model.download { return false }
        return model.sizeOnDisk > 0
    }
}
