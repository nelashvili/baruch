import SwiftUI

/// What the app says at its start.
extension EnvironmentValues {
    /// Offered on the screen before a call. Nil while there is no update, or something would be lost.
    @Entry public var updateOnStart: UpdateOnStart?
    /// Tells once, before a call, that the windows are left out of screenshots. macOS doesn't tell an app when one is taken.
    @Entry public var explainsScreenPrivacy = false
    /// Offers once, before a call, to use the names of a meeting's guests. Nil when there is nothing to offer.
    @Entry public var calendarOffer: CalendarOffer?
}

public struct CalendarOffer {
    let answer: @MainActor (_ isWanted: Bool) -> Void
    public init(answer: @escaping @MainActor (_ isWanted: Bool) -> Void) { self.answer = answer }
}

public struct UpdateOnStart {
    let version: String
    let restart: @MainActor () -> Void
    public init(version: String, restart: @escaping @MainActor () -> Void) { (self.version, self.restart) = (version, restart) }
}

/// Small, below everything else on the start screen.
struct StartNotices: View {
    @Environment(\.updateOnStart) private var update
    @Environment(\.explainsScreenPrivacy) private var explainsPrivacy
    @Environment(\.calendarOffer) private var calendar
    @Environment(\.openSettings) private var openSettings
    private let privacy = ScreenPrivacy.shared

    var body: some View {
        if let update {
            HStack(spacing: 8) {
                Text("Version \(update.version) is ready.").font(.system(size: 11)).foregroundStyle(Theme.muted)
                Button("Restart to update", action: update.restart).buttonStyle(PillButtonStyle())
            }
        }
        if let calendar {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "calendar").accessibilityHidden(true)
                Text("The names of a meeting's guests in your calendar can help \(Brand.name) tell who is speaking.")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Use them") { calendar.answer(true) }.buttonStyle(PillButtonStyle())
                Button("Hide", systemImage: "xmark") { calendar.answer(false) }.buttonStyle(IconButtonStyle()).help("Hide this. It is also in Settings.")
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        if explainsPrivacy, privacy.needsExplaining {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "eye.slash").accessibilityHidden(true)
                Text("\(Brand.name)'s windows don't show in screenshots or screen sharing, so others can't see your notes and answers.")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Settings…") { privacy.explained(); openSettings() }.buttonStyle(PillButtonStyle())
                Button("Hide", systemImage: "xmark") { privacy.explained() }.buttonStyle(IconButtonStyle()).help("Hide this")
            }
            .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
    }
}
