import SwiftUI

/// Asked once, before anything about how the app is used is kept or sent.
public struct UsageQuestionView: View {
    let details: URL
    let answer: @MainActor (Bool) -> Void
    let close: @MainActor () -> Void

    /// `close` is Escape, which is no answer.
    public init(details: URL, answer: @escaping @MainActor (Bool) -> Void, close: @escaping @MainActor () -> Void) {
        (self.details, self.answer, self.close) = (details, answer, close)
    }

    public var body: some View {
        VStack(spacing: 0) {
            MarkTile()
            Text("Help make \(Brand.name) better?")
                .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)
            VStack(spacing: 8) {
                Text("\(Brand.name) is free. Anonymous usage shows what to improve: which features are used and what fails, sent about once a day.")
                Text("Never what is said or written, names or files.")
            }
            .font(.system(size: 13)).foregroundStyle(Theme.body)
            .lineSpacing(2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            Link("See everything that is sent", destination: details).font(.system(size: 12)).padding(.top, 10)
            Button { answer(true) } label: { Text("OK, share").frame(maxWidth: .infinity) }
                .buttonStyle(PillButtonStyle(kind: .primary, large: true)).keyboardShortcut(.defaultAction)
                .padding(.top, 22)
            Button { answer(false) } label: { Text("Don't share").padding(.horizontal, 12).padding(.vertical, 6).contentShape(.rect) }
                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.body)
                .padding(.top, 8)
            Text("You can change this in Settings.").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 8)
        }
        .padding(28)
        .frame(width: 440)
        .background(Theme.card)
        .background { Button(String(), action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .tint(Theme.accent)
    }
}
