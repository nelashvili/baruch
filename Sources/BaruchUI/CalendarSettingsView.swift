import SwiftUI

/// Whether the guests of a meeting help to tell who is speaking, below `SettingsView`.
public struct CalendarSettingsView: View {
    @Binding var isOn: Bool
    let isDenied: Bool

    public init(isOn: Binding<Bool>, isDenied: Bool) { (_isOn, self.isDenied) = (isOn, isDenied) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Use names from my calendar").font(.system(size: 13)).foregroundStyle(Theme.text)
                    Text("The guests of the meeting that is on help \(Brand.name) tell who is speaking. Their names go to your AI provider, never in a private call.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(PillSwitchStyle())
            if isDenied {
                Text("macOS doesn't let \(Brand.name) read the calendar. Allow full access in System Settings > Privacy & Security > Calendars, then turn this on.")
                    .font(.system(size: 11)).foregroundStyle(Theme.amberText).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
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
