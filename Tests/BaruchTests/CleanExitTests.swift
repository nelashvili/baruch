import AppKit
import Testing
@testable import Baruch

@MainActor struct CleanExitTests {
    @Test func aSheetDoesNotKeepBaruchOpen() {
        _ = NSApplication.shared
        CleanExit.quitsDuringSheets()
        func window() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            return window
        }
        let (main, sheet) = (window(), window())
        #expect(sheet.preventsApplicationTerminationWhenModal)
        main.orderBack(nil)  // A window that isn't open gets no sheet.
        main.beginSheet(sheet)
        for _ in 0..<100 where sheet.preventsApplicationTerminationWhenModal { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        #expect(!sheet.preventsApplicationTerminationWhenModal)
        main.endSheet(sheet)
        main.close()
    }

    @Test func aCallThatCannotBeSavedIsLostOnlyIfTheUserSaysSo() {
        let before = (CleanExit.saveAll, CleanExit.isConfirmed, CleanExit.willQuit)
        defer { (CleanExit.saveAll, CleanExit.isConfirmed, CleanExit.willQuit) = before }
        var why: String?, says = false, asked: [String] = [], quits = 0
        CleanExit.saveAll = { why }
        CleanExit.isConfirmed = { asked.append($0.informativeText); return says }
        CleanExit.willQuit = { quits += 1 }
        func quit() -> NSApplication.TerminateReply { CleanExit().applicationShouldTerminate(NSApplication.shared) }
        #expect(quit() == .terminateNow && asked.isEmpty && quits == 1)
        why = "The disk is full."
        #expect(quit() == .terminateCancel && quits == 1)
        #expect(asked.count == 1 && asked[0].hasPrefix("The disk is full."))
        says = true
        #expect(quit() == .terminateNow && asked.count == 2 && quits == 2)
    }
}
