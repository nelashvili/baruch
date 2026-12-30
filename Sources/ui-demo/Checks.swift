import AppKit
import BaruchUI
import SwiftUI

/// Scrolls the live panel and changes the call underneath it, checking that what is being read stays put.
@MainActor enum Checks {
    @Observable final class Box {
        var call: LiveCall
        init(_ call: LiveCall) { self.call = call }
    }

    private struct Host: View {
        let box: Box
        let tab: LivePanelView.Tab
        var body: some View { LivePanelView(box.call, levels: { AudioLevels() }, tab: tab, actions: Screens.liveActions) }
    }

    static func run() async throws {
        var failures = 0
        func expect(_ name: String, _ passed: Bool) {
            print("\(passed ? "ok  " : "FAIL") \(name)")
            if !passed { failures += 1 }
        }

        let transcript = try await Panel(tab: .transcript) { call in
            call.answers = []
            for i in 0..<20 { call.transcript.append(line("Earlier line \(i), so there is something to scroll.")) }
        }
        expect("transcript opens at the newest line", transcript.gap < 4)
        transcript.box.call.transcript.append(line("A new line while following."))
        try await settle()
        expect("transcript follows new lines", transcript.gap < 4)
        try await transcript.scroll(to: 40)
        let before = transcript.offset
        let reading = try transcript.pixels(top: 100, height: 400)
        for i in 0..<3 { transcript.box.call.transcript.append(line("Line \(i) that arrives while reading back.")) }
        try await settle()
        expect("transcript holds still when scrolled up (\(before) to \(transcript.offset))", try transcript.pixels(top: 100, height: 400) == reading && transcript.gap > 4)

        // A Hebrew draft grows, and then its line takes its place.
        let draft = try await Panel(tab: .transcript) { call in
            call = Samples.drafting([])
            for i in 0..<20 { call.transcript.append(line("שורה קודמת \(i), כדי שיהיה מה לגלול.")) }
        }
        let words = "אז אם אני מבין נכון ה checkout החדש עולה לכולם כבר ביום שני אחרי הצהריים"
        draft.box.call.drafts = [LiveDraftText(side: .them, time: Date(), text: String(words.prefix(20)))]
        try await settle()
        draft.box.call.drafts[0].text = words
        try await settle()
        expect("transcript follows a draft", draft.gap < 4)
        let above = try draft.pixels(top: 300, height: 300), place = draft.offset
        let spoken = draft.box.call.drafts[0]
        draft.box.call.drafts = []
        draft.box.call.transcript.append(TranscriptLine(side: .them, time: spoken.time, text: words + "."))
        try await settle()
        expect("a line takes the place of its draft without a jump (\(place) to \(draft.offset))", try draft.pixels(top: 300, height: 300) == above && draft.gap < 4)
        try await draft.scroll(to: 40)
        let old = try draft.pixels(top: 100, height: 400)
        draft.box.call.drafts = [LiveDraftText(side: .me, time: Date(), text: words)]
        try await settle()
        expect("transcript holds still under a draft when scrolled up", try draft.pixels(top: 100, height: 400) == old)

        let notes = try await Panel(tab: .notes) {
            $0.answers = []
            $0.notes.followUps = []
            $0.notes.summary = Array(repeating: $0.notes.summary, count: 16).joined(separator: "\n")
        }
        try await notes.scroll(to: 60)
        let read = try notes.pixels(top: 200, height: 180)
        notes.box.call.notes = LiveNotes(summary: "Completely different.", decisions: [])
        try await settle()
        expect("notes hold still when scrolled (offset \(notes.offset))", try notes.pixels(top: 200, height: 180) == read)

        let translation = try await Panel(tab: .translation) { call in
            call = Samples.translated(to: .hebrew)
            (call.answers, call.notes.followUps) = ([], [])
            for i in 0..<20 { call.transcript.append(line("Earlier line \(i), so there is something to scroll.", "שורה קודמת \(i), כדי שיהיה מה לגלול.")) }
        }
        expect("translation opens at the newest line", translation.gap < 4)
        translation.box.call.transcript.append(line("A new line while following."))
        try await settle()
        translation.box.call.transcript[translation.box.call.transcript.count - 1].translation = "שורה חדשה שמתורגמת אחרי שנאמרה."
        try await settle()
        expect("translation follows new lines and their translations", translation.gap < 4)
        try await translation.scroll(to: 40)
        let translated = try translation.pixels(top: 160, height: 400), kept = translation.offset
        translation.box.call.transcript.append(line("A line that arrives while reading back.", "שורה שמגיעה תוך כדי קריאה."))
        try await settle()
        expect("translation holds still when scrolled up", try translation.pixels(top: 160, height: 400) == translated && translation.gap > 4)

        try translation.press("2")
        try await settle()
        expect("the transcript opens at its newest line (\(translation.gap))", translation.gap < 4 && translation.offset != kept)
        translation.box.call.transcript.append(line("A line while the translation is out of sight.", "שורה כשהתרגום לא נראה."))
        try await settle()
        expect("the transcript follows after a switch", translation.gap < 4)
        try translation.press("3")
        try await settle()
        expect("translation is where it was left (\(kept) to \(translation.offset))", try translation.pixels(top: 160, height: 400) == translated)
        translation.box.call.translation.isShown = false
        try await settle()
        expect("without a translation, the transcript shows", translation.gap < 4)

        let answer = try await Panel(tab: .notes)
        var growing = SuggestedAnswer(question: Samples.question, text: String(Samples.answer.prefix(80)), state: .streaming)
        answer.box.call.answers = [growing]
        try await settle()
        let start = try answer.pixels(top: 76, height: 66)
        for length in [120, 400] {
            growing.text = String((Samples.answer + " " + Samples.answer + " " + Samples.answer).prefix(length))
            answer.box.call.answers = [growing]
            try await settle()
            expect("the start stays in place at \(length) letters", try answer.pixels(top: 76, height: 66) == start)
        }
        if failures > 0 { exit(1) }
    }

    struct ScrollFailed: Error { let wanted, got: CGFloat }

    private static func line(_ text: String, _ translation: String? = nil) -> TranscriptLine {
        var line = TranscriptLine(side: .them, time: Date(), text: text)
        line.translation = translation
        return line
    }
    private static func settle() async throws { try await Task.sleep(for: .milliseconds(500)) }

    @MainActor private final class Panel {
        let box = Box(Samples.live())
        let window: NSWindow
        let host: NSView

        init(tab: LivePanelView.Tab, change: (inout LiveCall) -> Void = { _ in }) async throws {
            change(&box.call)
            box.call.clock = CallClock(accumulated: 60)
            host = NSHostingView(rootView: Host(box: box, tab: tab).transaction { $0.disablesAnimations = true })
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 760), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.setContentSize(NSSize(width: 400, height: 760))
            host.layoutSubtreeIfNeeded()
            try await settle()
        }

        /// The lowest scroll view in sight: that of the tab, not what is above it or a tab opened before.
        private var scrollView: NSScrollView {
            func find(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find) }
            return find(host).filter(isSeen).min { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }!
        }

        private func isSeen(_ view: NSView) -> Bool {
            sequence(first: view, next: \.superview).allSatisfy { $0.alphaValue > 0 && ($0.layer?.opacity ?? 1) > 0 }
        }

        /// ⌘ and a key.
        func press(_ key: String) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0),
                  window.performKeyEquivalent(with: event) else { throw CocoaError(.featureUnsupported) }
        }

        var offset: CGFloat { scrollView.contentView.bounds.minY }
        var gap: CGFloat { scrollView.documentView!.frame.height - scrollView.contentView.bounds.maxY }

        func scroll(to y: CGFloat) async throws {
            // Wheel events, so SwiftUI sees the user scrolling. A lazy list can revise its height on the way, so correct a few times.
            for _ in 0..<8 where abs(offset - y) >= 1 {
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(offset - y), wheel2: 0, wheel3: 0).flatMap(NSEvent.init)
                else { throw CocoaError(.featureUnsupported) }
                scrollView.scrollWheel(with: wheel)
                try await settle()
            }
            // Otherwise a scroll that never happened would look like a panel that moved.
            guard abs(offset - y) < 1 else { throw ScrollFailed(wanted: y, got: offset) }
        }

        /// Rows of the panel, measured from the top.
        func pixels(top: CGFloat, height: CGFloat) throws -> Data {
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsHigh) / host.bounds.height
            return Data(bytes: bitmap.bitmapData! + Int(top * scale) * bitmap.bytesPerRow, count: Int(height * scale) * bitmap.bytesPerRow)
        }
    }
}
