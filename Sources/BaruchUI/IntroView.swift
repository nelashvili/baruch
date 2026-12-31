import SwiftUI

/// What the app does, in three pictures. Shown at the first start; can be reopened later. The calls in them are made up.
public struct IntroView: View {
    let close: @MainActor () -> Void
    @State private var page: Int

    public init(page: Int = 0, close: @escaping @MainActor () -> Void) {
        self.close = close
        _page = State(initialValue: page)
    }

    private static let pages: [(title: LocalizedStringKey, line: LocalizedStringKey)] = [
        ("Know what to say", "Answers to what people ask, and facts with their source, as you talk."),
        ("Ask about past calls", "Connect an AI agent such as Claude Code in Settings, and it finds what you agreed."),
        ("Hang up, and the notes are done", "The summary, the decisions, and who does what by when."),
    ]
    private var isLast: Bool { page == Self.pages.count - 1 }

    public var body: some View {
        VStack(spacing: 0) {
            // All three are laid out, so the sheet is as tall as the tallest and doesn't jump.
            ZStack {
                ForEach(Self.pages.indices, id: \.self) { index in
                    picture(index).opacity(index == page ? 1 : 0)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Theme.fill)
            .disabled(true).allowsHitTesting(false).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(Self.pages[page].title)
                    .font(.system(size: 20, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.pages[page].line).font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.top, 22)
            buttons.padding(20)
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.card)
        .tint(Theme.accent)
    }

    private var buttons: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(Self.pages.indices, id: \.self) { Circle().fill($0 == page ? Theme.brand : Theme.border).frame(width: 6, height: 6) }
            }
            .accessibilityElement().accessibilityLabel("Page \(page + 1) of \(Self.pages.count)")
            HStack {
                // Still there on the last page, unseen, for Escape.
                Button("Skip", action: close).buttonStyle(PillButtonStyle(kind: .quiet, large: true)).keyboardShortcut(.cancelAction)
                    .opacity(isLast ? 0 : 1).allowsHitTesting(!isLast).accessibilityHidden(isLast)
                Spacer()
                Button(isLast ? "Done" : "Next") { if isLast { close() } else { page += 1 } }
                    .buttonStyle(PillButtonStyle(kind: .primary, large: true)).keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: The pictures

    @ViewBuilder private func picture(_ index: Int) -> some View {
        switch index {
        case 0: duringCall
        case 1: agent
        default: notes
        }
    }

    private var duringCall: some View {
        VStack(spacing: 12) {
            AnswerCard(answer: SuggestedAnswer(question: String(localized: "What price per seat did we agree on, and how long does it hold?"),
                                               text: String(localized: "42 dollars a seat for 120 seats, and the price is fixed until March 31."), state: .done),
                       translation: nil, isCurrent: true, maxHeight: 200, copy: { _ in }, showCurrent: {})
            LookupCard(lookup: LookedUp(query: String(localized: "Harbor Books: price per seat"), facts: [
                .init(text: String(localized: "You offered 42 dollars a seat for 120 seats, fixed until March 31."), source: String(localized: "Gmail: Renewal terms, Dec 9")),
            ]), maxHeight: 200, hide: {})
        }
        .frame(width: 400)
    }

    private var agent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Claude Code").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: ">").foregroundStyle(Theme.muted)
                Text("What did I promise Maya about the renewal?").foregroundStyle(Theme.text)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "●").foregroundStyle(Theme.greenText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(Brand.name) - search_calls").foregroundStyle(Theme.text)
                    Text("Renewal with Harbor Books, Dec 16").foregroundStyle(Theme.muted)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "●").foregroundStyle(Theme.muted)
                Text("On December 16 you agreed on 42 dollars a seat, and promised her the security summary the same day and the contract by Tuesday.")
                    .foregroundStyle(Theme.text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(18)
        .frame(width: 440, alignment: .leading)
        .card()
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Renewal with Harbor Books").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Text(verbatim: callFacts(String(localized: "Dec 16"), 1330, "Zoom")).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            SectionLabel("Decisions")
            BulletList(items: [String(localized: "Renew for 120 seats at 42 dollars a seat."), String(localized: "Training for new teams is included.")])
            SectionLabel("Action items")
            ActionItemRow(item: ActionItem(task: String(localized: "Send Maya the security summary"), owner: String(localized: "Me"), due: String(localized: "Today")))
            ActionItemRow(item: ActionItem(task: String(localized: "Take the offer to finance"), owner: "Maya", due: String(localized: "Monday")))
        }
        .padding(18)
        .frame(width: 400, alignment: .leading)
        .card()
    }
}
