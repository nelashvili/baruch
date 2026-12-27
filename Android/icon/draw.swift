import AppKit
import SwiftUI

/// Android cuts the icon to its own shape, so it gets the tile and the drawing apart. Of the 108 units it gives, the middle 72
/// always show; the Mac's tile goes there, and the pen runs on beyond it.
private let shown = 72.0 / 108

@main @MainActor enum Draw {
    static func main() throws {
        let res = URL(filePath: CommandLine.arguments[1]), side = 432.0
        let icon = BaruchAppIcon(side: side * shown / 0.8047)  // so that its tile is as wide as what shows
        let front = ZStack { icon.stroke; icon.pen }.frame(width: side * shown, height: side * shown).frame(width: side, height: side)
        try save(front, res.appending(path: "drawable-nodpi/icon_front.png"))
        // The tile's colours, going on past what shows.
        try save(Rectangle().fill(icon.gradient(0x1F6B66, 0x072423)).frame(width: side, height: side * shown).frame(width: side, height: side).background {
            VStack(spacing: 0) { Color(red: 0x1F / 255, green: 0x6B / 255, blue: 0x66 / 255); Color(red: 0x07 / 255, green: 0x24 / 255, blue: 0x23 / 255) }
        }, res.appending(path: "drawable-nodpi/icon_back.png"))
        try save(BaruchAppIcon(side: 384), res.appending(path: "drawable-nodpi/mark.png"))
        // The menu bar's mark, in one colour: for notifications, the tile and themed icons.
        try vector(ReedArt.glyph, grid: 100, dp: 24, margin: 0).write(to: res.appending(path: "drawable/note.xml"), atomically: true, encoding: .utf8)
        try vector(ReedArt.glyph, grid: 100, dp: 108, margin: 58).write(to: res.appending(path: "drawable/icon_themed.xml"), atomically: true, encoding: .utf8)
    }

    private static func save(_ view: some View, _ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        try NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!.write(to: file)
    }

    private static func vector(_ path: Path, grid: Double, dp: Int, margin: Double) -> String {
        func n(_ p: CGPoint) -> String { String(format: "%.1f,%.1f", p.x + margin, p.y + margin) }
        var data = ""
        path.forEach { part in
            switch part {
            case .move(let to): data += "M\(n(to))"
            case .line(let to): data += "L\(n(to))"
            case .quadCurve(let to, let c): data += "Q\(n(c)) \(n(to))"
            case .curve(let to, let a, let b): data += "C\(n(a)) \(n(b)) \(n(to))"
            case .closeSubpath: data += "Z"
            }
        }
        let size = Int(grid + 2 * margin)
        return """
            <!-- Drawn by Android/icon/draw.sh from the Mac app's mark. -->
            <vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="\(dp)dp" android:height="\(dp)dp" android:viewportWidth="\(size)" android:viewportHeight="\(size)">
                <path android:fillColor="#FFFFFF" android:pathData="\(data)"/>
            </vector>

            """
    }
}
