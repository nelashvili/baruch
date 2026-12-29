import SwiftUI

public enum UpdateState: Equatable, Sendable {
    case idle, checking, downloading, upToDate
    /// This version goes in at the next restart.
    case ready(String)
    /// This version is out, but the app can't replace itself where it is.
    case needsDownload(String, URL)
    case failed(String)
}

/// For an app that updates itself, below `SettingsView`. A host with its own updates leaves it out.
public struct UpdateSettingsView: View {
    let version: String
    let state: UpdateState
    @Binding var isAutomatic: Bool
    /// False during a call, which needs the network and the Mac for itself.
    let canCheck: Bool
    /// False while something would be lost.
    let canRestart: Bool
    let check, restart: @MainActor () -> Void

    public init(version: String, state: UpdateState, isAutomatic: Binding<Bool>, canCheck: Bool = true, canRestart: Bool, check: @escaping @MainActor () -> Void, restart: @escaping @MainActor () -> Void) {
        (self.version, self.state, _isAutomatic, self.canCheck, self.canRestart, self.check, self.restart) = (version, state, isAutomatic, canCheck, canRestart, check, restart)
    }

    public var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $isAutomatic) { label(Text("Update automatically"), Text("Looks on GitHub at every start and about once an hour, never during a call. Never restarts during one either.")) }
                .toggleStyle(PillSwitchStyle())
                .padding(.horizontal, 16).padding(.vertical, 8)
            Divider().overlay(Theme.border)
            HStack(spacing: 8) {
                label(Text("\(Brand.current.name) \(version)"), status)
                Spacer(minLength: 0)
                switch state {
                case .ready: Button("Restart to update", action: restart).buttonStyle(PillButtonStyle(kind: .primary)).disabled(!canRestart)
                case .needsDownload(_, let page): Link("Download", destination: page).buttonStyle(PillButtonStyle())
                case .checking, .downloading: ProgressView().controlSize(.small)
                case .idle, .upToDate, .failed: Button("Check now", action: check).buttonStyle(PillButtonStyle()).disabled(!canCheck)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 46)
        }
        .card()
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .tint(Theme.accent)
    }

    private var status: Text? {
        switch state {
        case .idle: nil
        case .checking: Text("Checking…")
        case .downloading: Text("Downloading the update…")
        case .upToDate: Text("This is the newest version.")
        case .ready(let new): Text("Version \(new) is ready.")
        case .needsDownload(let new, _): Text("Version \(new) is out. \(Brand.current.name) can't replace itself where it is now.")
        case .failed(let why): Text(verbatim: why)
        }
    }

    private func label(_ title: Text, _ detail: Text?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            title.font(.system(size: 13)).foregroundStyle(Theme.text)
            detail?.font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}
