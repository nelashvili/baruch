import SwiftUI

// MARK: Buttons

struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    var kind = Kind.secondary
    var large = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 14 : 12, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, large ? 20 : 12)
            .frame(minHeight: large ? 38 : 28)
            .background(background(pressed: configuration.isPressed), in: .capsule(style: .circular))
            .overlay { if kind == .secondary { Capsule(style: .circular).strokeBorder(Theme.border) } }
            .contentShape(.capsule)
            .contentShape(.focusEffect, .capsule)
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: .white
        case .secondary: Theme.text
        case .quiet: Theme.brandText
        }
    }

    private func background(pressed: Bool) -> Color {
        let active = enabled && (hovering || pressed)
        return switch kind {
        case .primary: active ? Theme.brandPressed : Theme.brand
        case .secondary: active ? Theme.fill : Theme.card
        case .quiet: active ? Theme.brandTint : .clear
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var tint = Theme.muted
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering && enabled ? Theme.text : tint)
            .frame(width: 28, height: 28)
            .background(enabled && (hovering || configuration.isPressed) ? Theme.fill : .clear, in: .circle)
            .contentShape(.circle)
            .contentShape(.focusEffect, .circle)
            .opacity(enabled ? 1 : 0.35)
            .onHover { hovering = $0 }
    }
}

/// Copies through the caller's action and says so for a moment.
struct CopyButton: View {
    var title: LocalizedStringKey = "Copy"
    let action: @MainActor () -> Void
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc") {
            action()
            copied = true
            copies += 1
        }
        .task(id: copies) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = false }
        }
    }
}

/// Meridian's pill navigation. VoiceOver sees an ordinary picker.
struct PillTabs<Value: Hashable>: View {
    let title: LocalizedStringKey
    let options: [(label: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button(option.label) { selection = option.value }
                    .buttonStyle(TabStyle(selected: selection == option.value))
                    .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.fill, in: .capsule)
        // The buttons themselves, not a picker standing in for them: its choices are laid out elsewhere than what is seen.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private struct TabStyle: ButtonStyle {
        let selected: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? Theme.text : Theme.muted)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background { if selected { Capsule().fill(Theme.raised).shadow(color: .black.opacity(0.12), radius: 1, y: 0.5) } }
                .contentShape(.capsule)
                .contentShape(.focusEffect, .capsule)
        }
    }
}

/// Keeps its colour while another app is in front, as in most calls; the system's switch turns grey then.
struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label.font(.system(size: 12)).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Capsule(style: .circular).fill(on ? Theme.brand : Theme.fill)
                    .strokeBorder(on ? .clear : Theme.muted)
                    .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? .white : Theme.muted).padding(3) }
                    .frame(width: 28, height: 16)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct PillProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geo in
            Capsule().fill(Theme.fill)
            Capsule().fill(Theme.accent).frame(width: max(6, geo.size.width * (configuration.fractionCompleted ?? 0)))
        }
        .frame(height: 6)
    }
}

// MARK: Small pieces

struct SectionLabel: View {
    let title: Text
    init(_ title: LocalizedStringKey) { self.title = Text(title) }
    init(verbatim title: String) { self.title = Text(verbatim: title) }

    var body: some View {
        title
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Chip: View {
    enum Tone { case neutral, brand, amber, green }
    let text: String
    var icon: String?
    var tone = Tone.neutral

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).accessibilityHidden(true) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(background, in: .capsule)
    }

    private var foreground: Color {
        switch tone {
        case .neutral: Theme.muted
        case .brand: Theme.brandText
        case .amber: Theme.amberText
        case .green: Theme.greenText
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: Theme.fill
        case .brand: Theme.brandTint
        case .amber: Theme.amberTint
        case .green: Theme.greenTint
        }
    }
}

/// A command to paste in Terminal, left to right in every language.
struct CommandRow: View {
    let command: String

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .buttonStyle(IconButtonStyle())
            .help("Copy command")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(Theme.fill, in: .rect(cornerRadius: 10, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct BulletList: View {
    let items: [String]
    var icon = "checkmark"
    var size: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: size - 3, weight: .semibold))
                        .foregroundStyle(Theme.brandText)
                        .accessibilityHidden(true)
                    Text(item)
                        .font(.system(size: size))
                        .foregroundStyle(Theme.body)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .directed(by: item)
            }
        }
        .environment(\.blockLanguage, CallTextDirection.language(of: items))
    }
}

/// A summary: lines starting with "- " are points, anything else is a paragraph. Older calls have only a paragraph.
struct SummaryText: View {
    let text: String
    var spacing: CGFloat = 7

    var body: some View {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let isPoint = line.hasPrefix("- ")
                let words = isPoint ? String(line.dropFirst(2)) : line
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if isPoint { Text(verbatim: "•").foregroundStyle(Theme.brandText).accessibilityHidden(true) }
                    Text(words).foregroundStyle(Theme.text).lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.bottom, !isPoint && index < lines.count - 1 ? 3 : 0)
                .directed(by: words)
            }
        }
        .font(.system(size: 13))
        .environment(\.blockLanguage, CallTextDirection.language(of: lines))
    }
}

struct TranscriptList: View {
    let lines: [TranscriptLine]
    /// Each is shown where its line will be.
    var drafts: [LiveDraftText] = []
    var size: CGFloat = 13
    /// Lines that have a translation show it, with what was said below it.
    var isTranslated = false
    /// Nil when names aren't the user's to change.
    var rename: RenameSpeaker?
    /// Told while the user types a name, so the list can hold still.
    var isNaming: @MainActor (Bool) -> Void = { _ in }

    var body: some View {
        let rows = TranscriptEntry.all(lines, drafts)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                // Consecutive lines from one side read as a paragraph group under a single name.
                // Without names there is only the time to tell them apart.
                let line = row.line, before = index == 0 ? nil : rows[index - 1].line
                let first = before.map { $0.label != line.label || line.label.isEmpty && $0.time != line.time } ?? true
                Group {
                    if row.isDraft { DraftRow(line: line, isFirst: first, size: size) } else {
                        TranscriptRow(line: line, translation: isTranslated && line.translation != line.text ? line.translation : nil, isFirst: first, size: size, names: { Set(lines.compactMap(\.changeableName)) }, rename: rename, isNaming: isNaming)
                    }
                }
                .padding(.top, index == 0 ? 0 : first ? 14 : 4)
            }
        }
    }
}

/// What the list shows: a line, or a draft where its line will go.
struct TranscriptEntry: Identifiable {
    enum ID: Hashable { case line(UUID), draft(Side) }
    let id: ID
    let line: TranscriptLine
    var isDraft: Bool { if case .draft = id { true } else { false } }

    static func all(_ lines: [TranscriptLine], _ drafts: [LiveDraftText]) -> [TranscriptEntry] {
        var rows = lines.map { TranscriptEntry(id: .line($0.id), line: $0) }
        for draft in drafts {
            // Where `CallSession` puts a finished line: after those that began before it.
            rows.insert(.init(id: .draft(draft.side), line: draft.line), at: rows.lastIndex { $0.line.time <= draft.time }.map { $0 + 1 } ?? 0)
        }
        return rows
    }
}

/// Words that are still being spoken. Nothing can be done with them but look.
private struct DraftRow: View {
    let line: TranscriptLine
    let isFirst: Bool
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if isFirst {
                HStack(spacing: 6) {
                    if !line.label.isEmpty { SpeakerLabel(line: line) }
                    LineTime(time: line.time)
                }
            }
            Text(verbatim: line.text + "…")
                .font(.slanted(size: size))
                .foregroundStyle(Theme.muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .directed(by: line.text)
        .environment(\.blockLanguage, line.language)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Draft")
        .accessibilityValue(Text(verbatim: line.text))
    }
}

private extension Font {
    /// The system's font has no italic Hebrew, so its letters are slanted.
    static func slanted(size: CGFloat) -> Font {
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateCopyWithAttributes(NSFont.systemFont(ofSize: size), size, &slant, nil))
    }
}

private struct SpeakerLabel: View {
    let line: TranscriptLine
    var body: some View {
        Text(line.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(line.side == .me ? Theme.brandText : Theme.text)
    }
}

private struct LineTime: View {
    let time: Date
    var body: some View {
        Text(time, format: .dateTime.hour().minute()).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted)
    }
}

/// Everyone shown by the first name gets the second.
public typealias RenameSpeaker = @MainActor (_ was: String, _ name: String) -> Void

private struct TranscriptRow: View {
    let line: TranscriptLine
    /// Shown in place of the text, which goes below it.
    let translation: String?
    let isFirst: Bool
    let size: CGFloat
    /// Everyone's in the call.
    let names: @MainActor () -> Set<String>
    let rename: RenameSpeaker?
    let isNaming: @MainActor (Bool) -> Void
    /// The name being changed, as it was when the user began.
    @State private var naming: String?
    @State private var isPointedAt = false

    var body: some View {
        let changeable = rename == nil ? nil : line.changeableName
        VStack(alignment: .leading, spacing: 3) {
            if isFirst {
                HStack(spacing: 6) {
                    if !line.label.isEmpty {
                        if let changeable {
                            Button { naming = changeable } label: {
                                HStack(spacing: 4) {
                                    name.underline(isPointedAt)
                                    if line.isUnnamed { Text(Image(systemName: "pencil")).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted) }
                                }
                                .contentShape(.rect)
                            }
                                .buttonStyle(.plain).focusable(false)
                                .onHover { isPointedAt = $0 }
                                .help("Click to rename")
                                .contextMenu { Button("Rename “\(changeable)”…") { naming = changeable } }
                        } else { name }
                    }
                    LineTime(time: line.time)
                }
                .popover(isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, arrowEdge: .top) {  // Over what was said before, not over these words.
                    if let naming { SpeakerNameField(was: naming, others: names().subtracting([naming]), rename: rename ?? { _, _ in }) { self.naming = nil } }
                }
            }
            Text(translation ?? line.text)
                .font(.system(size: size))
                .foregroundStyle(line.isFinal ? Theme.body : Theme.muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if translation != nil {
                Text(line.text)
                    .font(.system(size: size - 2))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .directed(by: line.text)
                    .environment(\.blockLanguage, line.language)
                    .padding(.bottom, 4)
            }
        }
        .directed(by: translation ?? line.text)
        .environment(\.blockLanguage, translation == nil ? line.language : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: (line.label.isEmpty ? "" : "\(line.label): ") + (translation.map { "\($0)\n" } ?? "") + line.text))
        .accessibilityActions { if isFirst, let changeable { Button("Rename “\(changeable)”…") { naming = changeable } } }
        .onChange(of: naming != nil) { isNaming(naming != nil) }
        .onDisappear { if naming != nil { isNaming(false) } }
    }

    private var name: some View { SpeakerLabel(line: line) }
}

/// The small field a speaker's name opens.
public struct SpeakerNameField: View {
    let was: String
    let others: Set<String>
    let rename: RenameSpeaker
    let close: @MainActor () -> Void
    @State private var name: String
    @FocusState private var isFocused: Bool

    /// `others` are the other names in the call. `typed` is what the field begins with, for pictures.
    public init(was: String, others: Set<String> = [], typed: String? = nil, rename: @escaping RenameSpeaker, close: @escaping @MainActor () -> Void) {
        (self.was, self.others, self.rename, self.close) = (was, others, rename, close)
        _name = State(initialValue: typed ?? was)
    }

    private var entry: NameEntry { NameEntry(name, was: was, others: others) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text)
                    .focused($isFocused).onAppear { isFocused = true }
                    .onSubmit(save)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Theme.fill, in: .rect(cornerRadius: 8, style: .continuous))
                Button(entry.joins ? "Join" : "Rename", action: save).buttonStyle(PillButtonStyle(kind: .primary)).fixedSize().disabled(entry.name == nil)
            }
            caption
                .font(.system(size: 11)).foregroundStyle(entry.joins ? Theme.amberText : Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(width: 260)
        .onExitCommand(perform: close)
        .tint(Theme.accent)
    }

    private var caption: Text {
        switch entry {
        case .empty: Text("Type a name.")
        case .reserved(let name): Text("“\(name)” can't be used as a name here.")
        case .joins(let name): Text("\(name) is already in this call. Their lines will be joined, and this can't be undone.")
        case .same, .new: Text("Changes “\(was)” everywhere in this call.")
        }
    }

    private func save() {
        if let name = entry.name { rename(was, name) } else if entry != .same { return }
        close()
    }
}

/// What the user typed in place of a speaker's name.
enum NameEntry: Equatable {
    case same, empty, reserved(String), new(String)
    /// Someone else in the call has it, spelled like this.
    case joins(String)

    init(_ typed: String, was: String, others: Set<String>) {
        let typed = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self = if typed.isEmpty { .empty } else if typed == was { .same }
            else if TranscriptLine.isReserved(typed) { .reserved(typed) }
            else if let other = others.first(where: { TranscriptLine.isSame($0, typed) }) { .joins(other) }
            else { .new(typed) }
    }

    var joins: Bool { if case .joins = self { true } else { false } }
    /// The name to give, if it can be given.
    var name: String? {
        switch self {
        case .new(let name), .joins(let name): name
        case .same, .empty, .reserved: nil
        }
    }
}

/// Words that scroll once they are too tall. A fade at the bottom says there is more to scroll to.
struct FadingScroll<Content: View>: View {
    /// Nil takes the room there is.
    var maxHeight: CGFloat?
    /// Goes back to the top when this changes.
    var newest: UUID?
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 20
    @State private var hasMore = false
    @State private var scroll = ScrollPosition()

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollPosition($scroll)
        .frame(height: maxHeight.map { min(contentHeight, $0) })
        .frame(maxHeight: contentHeight)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 4 } action: { hasMore = $1 }
        .onChange(of: newest) { scroll.scrollTo(edge: .top) }
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(hasMore && maxHeight.map { contentHeight > $0 } ?? true ? 0.05 : 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(28, contentHeight))
            }
        }
    }
}

extension Side {
    var label: String { self == .me ? String(localized: "Me") : String(localized: "Them") }
}

func clockText(_ seconds: TimeInterval) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
}

/// When, how long and where, as far as it is known.
func callFacts(_ date: String, _ duration: TimeInterval, _ appName: String) -> String {
    [date, durationText(duration), appName].filter { !$0.isEmpty }.joined(separator: " · ")
}

func durationText(_ seconds: TimeInterval) -> String {
    let minutes = max(1, Int((seconds / 60).rounded()))
    let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
    if hours == 0 { return String(localized: "\(minutes) min") }
    return rest == 0 ? String(localized: "\(hours) hr") : String(localized: "\(hours) hr \(rest) min")
}
