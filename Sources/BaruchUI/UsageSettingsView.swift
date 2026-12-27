import SwiftUI

/// For an app that sends how it is used, below `SettingsView`. A host leaves it out.
public struct UsageSettingsView: View {
    @Binding var isOn: Bool
    let details: URL

    public init(isOn: Binding<Bool>, details: URL) { (_isOn, self.details) = (isOn, details) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Share anonymous usage").font(.system(size: 13)).foregroundStyle(Theme.text)
                    Text("Which features are used and what fails, sent about once a day. Never what is said or written, names or files.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(PillSwitchStyle())
            Link("See everything that is sent", destination: details).font(.system(size: 11)).padding(.top, 4)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .card()
        .padding([.horizontal, .bottom], 20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.window)
        .tint(Theme.accent)
    }
}
