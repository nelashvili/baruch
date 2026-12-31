import AppKit
import Testing
@testable import BaruchScreen

struct ActiveSpeakerTests {
    private let names = ["Noa Katz", "Dana Levi", "Rafi Cohen", "Omri Golan", "Maya Shir", "You"]

    /// A made-up gallery of six tiles, 1280 x 720, with the given tiles outlined in `color`.
    private func gallery(outlined: [Int], color: NSColor, names: [String]? = nil, fromTheRight: Bool = false, size textSize: Double = 22) -> CGImage {
        let names = names ?? self.names
        let size = CGSize(width: 1280, height: 720)
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(srgbRed: 0.125, green: 0.13, blue: 0.14, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        for (index, name) in names.enumerated() {
            let tile = CGRect(x: 24 + Double(index % 3) * 416, y: 24 + Double(index / 3) * 340, width: 400, height: 324)
            NSColor(srgbRed: 0.24, green: 0.25, blue: 0.26, alpha: 1).setFill()
            NSBezierPath(roundedRect: tile, xRadius: 10, yRadius: 10).fill()
            // A colored avatar, filled, which isn't an outline.
            NSColor(srgbRed: 0.1, green: 0.45, blue: 0.91, alpha: 1).setFill()
            NSBezierPath(ovalIn: CGRect(x: tile.midX - 50, y: tile.midY - 60, width: 100, height: 100)).fill()
            let label = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: textSize, weight: .medium), .foregroundColor: NSColor.white,
            ])
            label.draw(at: CGPoint(x: fromTheRight ? tile.maxX - 14 - label.size().width : tile.minX + 14, y: tile.maxY - 40))
            if outlined.contains(index) {
                color.setStroke()
                let path = NSBezierPath(roundedRect: tile.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
                path.lineWidth = 4
                path.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private let meetBlue = NSColor(srgbRed: 0.54, green: 0.71, blue: 0.97, alpha: 1)
    private let zoomGreen = NSColor(srgbRed: 0.14, green: 0.85, blue: 0.35, alpha: 1)

    @Test func readsTheNameInTheOutlinedTile() async throws {
        let reader = TextReader()
        #expect(await ActiveSpeaker.name(in: gallery(outlined: [1], color: meetBlue), reader: reader) == "Dana Levi")
        #expect(await ActiveSpeaker.name(in: gallery(outlined: [3], color: zoomGreen), reader: reader) == "Omri Golan")
    }

    @Test func findsTheOutlineWhereItIs() throws {
        let box = try #require(ActiveSpeaker.outline(in: gallery(outlined: [4], color: meetBlue)))
        #expect(abs(box.minX - 440.0 / 1280) < 0.01 && abs(box.minY - 364.0 / 720) < 0.01)
    }

    @Test func noOutlineOrTwoOutlinesSayNothing() {
        #expect(ActiveSpeaker.outline(in: gallery(outlined: [], color: meetBlue)) == nil)
        #expect(ActiveSpeaker.outline(in: gallery(outlined: [0, 2], color: meetBlue)) == nil)
    }

    @Test func picksTheLabelNearTheBottomLeft() {
        var reading = TextReading()
        reading.lines = [
            .init(text: "Presenting", box: CGRect(x: 0.40, y: 0.10, width: 0.10, height: 0.03)),
            .init(text: "Rafi Cohen (Host)", box: CGRect(x: 0.36, y: 0.40, width: 0.12, height: 0.03)),
            .init(text: "Q3 numbers", box: CGRect(x: 0.40, y: 0.25, width: 0.10, height: 0.03)),
            .init(text: "Elsewhere", box: CGRect(x: 0.80, y: 0.40, width: 0.10, height: 0.03)),
        ]
        let box = CGRect(x: 0.35, y: 0.05, width: 0.30, height: 0.40)
        #expect(ActiveSpeaker.name(in: reading, inside: box) == "Rafi Cohen")
        // The user's own tile has nobody else's name in it.
        #expect(ActiveSpeaker.name(in: reading, inside: box, ignoring: ["Rafi Cohen"]) == nil)
    }

    @Test func readsANameOnTheRight() async throws {
        #expect(await ActiveSpeaker.name(in: gallery(outlined: [1], color: meetBlue, fromTheRight: true), reader: TextReader()) == "Dana Levi")
        #expect(await ActiveSpeaker.name(in: gallery(outlined: [5], color: meetBlue, fromTheRight: true), reader: TextReader()) == nil)
    }

    /// macOS 27 doesn't read Hebrew, and what it makes of it isn't anybody's name.
    @Test func aHebrewNameIsReadRightOrNotAtAll() async throws {
        let names = ["דנה לוי", "נועם", "גיל דהן", "דניאל", "יוסי אדלר", "עדי", "אילן", "דוד", "זיו", "הילה", "חיים", "רותם", "נטע", "חן", "ורד", "דנה (אני)", "דנה לוי (You)", "נועה (מארח)"]
        let reader = TextReader()
        for (place, name) in names.enumerated() {
            for (fromTheRight, size) in [(false, 22.0), (true, 16.0), (false, 14.0), (true, 28.0)] {
                let image = gallery(outlined: [place % 6], color: meetBlue, names: Array(repeating: name, count: 6), fromTheRight: fromTheRight, size: size)
                let read = await ActiveSpeaker.name(in: image, reader: reader)
                #expect(read == nil || TextReader.readsHebrew && name.hasPrefix(read!), "\(name) as \(read ?? "")")
            }
        }
        #expect(await ActiveSpeaker.name(in: gallery(outlined: [1], color: meetBlue, names: names.map { _ in "Dana Levi (אני)" }.dropLast(12)), reader: reader) == "Dana Levi")
    }

    @Test func hebrewLabelsAreNoNames() {
        func name(_ text: String) -> String? {
            var reading = TextReading()
            reading.lines = [.init(text: text, box: CGRect(x: 0.5, y: 0.4, width: 0.12, height: 0.03))]
            return ActiveSpeaker.name(in: reading, inside: CGRect(x: 0.35, y: 0.05, width: 0.30, height: 0.40), readsHebrew: true)
        }
        #expect(name("דנה לוי (מארח/ת)") == "דנה לוי" && name("דנה לוי (אני)") == "דנה לוי" && name("את/ה") == nil && name("דנה") == "דנה")
    }

    @Test func aNameLooksLikeOne() {
        for name in ["Dana Levi", "Noam", "Tal", "O'Brien", "McKay", "Ann-Marie", "DANA LEVI", "dana levi", "Board Room 4", "J. R. Smith", "Li Wei", "IT Support"] {
            #expect(ActiveSpeaker.isSurelyAName(name, isSure: true), "\(name)")
        }
        for name in ["TIT", "DVI", "AT Y", "INIT", "17TX 'O1", "17 02T", "In", "aza", "DAn", "D'n", "You) \"7 nIT"] {
            #expect(!ActiveSpeaker.isSurelyAName(name, isSure: true), "\(name)")
        }
        #expect(!ActiveSpeaker.isSurelyAName("Dana", isSure: false) && ActiveSpeaker.isSurelyAName("José", isSure: false))
    }
}
