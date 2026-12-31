import SwiftUI

/// Whether a notification offers notes when a call begins, below `SettingsView`.
public struct MeetingSettingsView: View {
    public enum Permission: Equatable, Sendable { case allowed, notAsked, denied }
    @Binding var isOn: Bool
    let permission: Permission
    /// Asks macOS for the permission, or leads to where it was refused.
    let allow: @MainActor () -> Void

    public init(isOn: Binding<Bool>, permission: Permission, allow: @escaping @MainActor () -> Void) { (_isOn, self.permission, self.allow) = (isOn, permission, allow) }

    public var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask when a call begins").font(.system(size: 13)).foregroundStyle(Theme.text)
                    detail(Text("A notification asks whether to take notes, also while \(Brand.name) is only in the menu bar.")).foregroundStyle(Theme.muted)
                }
            }
            .toggleStyle(PillSwitchStyle())
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 46)
            if isOn, permission != .allowed {
                Divider().overlay(Theme.border)
                HStack(spacing: 8) {
                    detail(permission == .denied ? Text("Notifications are off for \(Brand.name) in System Settings.") : Text("macOS has to allow notifications first."))
                        .foregroundStyle(Theme.amberText)
                    Spacer(minLength: 0)
                    Button(permission == .denied ? "Open System Settings" : "Allow…", action: allow).buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(minHeight: 46)
            }
        }
        .card()
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .tint(Theme.accent)
    }

    private func detail(_ text: Text) -> some View {
        text.font(.system(size: 11)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}
