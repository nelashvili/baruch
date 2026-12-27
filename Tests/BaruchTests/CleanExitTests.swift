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
}
