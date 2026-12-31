import SwiftUI

/// What Baruch keeps on this Mac, and how to be rid of it. Closed until it is asked for: few people need it.
public struct DataSettingsView: View {
    let hasVoice: Bool
    /// Nil where Baruch isn't an app of its own to remove.
    let uninstall: (@MainActor () -> Void)?
    /// False while a call or its notes would be lost.
    let canUninstall: Bool
    let forgetVoice: @MainActor () -> Void
    @State private var isOpen: Bool

    public init(hasVoice: Bool, canUninstall: Bool, isOpen: Bool = false, forgetVoice: @escaping @MainActor () -> Void, uninstall: (@MainActor () -> Void)?) {
        (self.hasVoice, self.canUninstall, self.forgetVoice, self.uninstall) = (hasVoice, canUninstall, forgetVoice, uninstall)
        _isOpen = State(initialValue: isOpen)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.forward").font(.system(size: 9, weight: .semibold))
                    Text("Data on this Mac").font(.system(size: 11))
                }
                .foregroundStyle(Theme.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 16)
            .accessibilityValue(isOpen ? Text("Open") : Text("Closed"))
            if isOpen {
                VStack(spacing: 0) {
                    row(Text("Your voice"), hasVoice ? Text("Numbers that tell you from other people in the room, without sound. Later calls can teach them again.") : Text("Nothing is kept.")) {
                        Button("Forget", action: forgetVoice).disabled(!hasVoice).accessibilityLabel(Text("Forget my voice"))
                    }
                    if let uninstall {
                        Divider().overlay(Theme.border)
                        row(Text("Remove \(Brand.name)"), Text("Also deletes its models, your voice and the settings, and your calls if you want. Dragging the app to the Trash leaves them all on this Mac.")) {
                            Button("Remove…", action: uninstall).disabled(!canUninstall)
                        }
                    }
                }
                .card()
            }
        }
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
    }

    private func row(_ title: Text, _ detail: Text, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                title.font(.system(size: 13)).foregroundStyle(Theme.text)
                detail.font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            button().buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 46)
    }
}
