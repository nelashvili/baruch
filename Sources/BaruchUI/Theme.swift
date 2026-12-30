import AppKit
import SwiftUI

/// Colours, radii and type, taken from Meridian: zinc neutrals, soft tints for status, and one accent, teal.
enum Theme {
    /// Light and dark hex.
    typealias Shade = (light: UInt32, dark: UInt32)

    static let windowHex: Shade = (0xFAFAFA, 0x09090B)
    static let window = dynamic(windowHex.light, windowHex.dark)
    static let cardHex: Shade = (0xFFFFFF, 0x18181B)
    static let card = dynamic(cardHex.light, cardHex.dark)
    static let fill = dynamic(0xF4F4F5, 0x27272A)
    /// The selected pill, on top of `fill`.
    static let raised = dynamic(0xFFFFFF, 0x3F3F46)
    static let border = dynamic(0xE4E4E7, 0x2E2E33)
    static let text = dynamic(0x18181B, 0xF4F4F5)
    static let body = dynamic(0x3F3F46, 0xD4D4D8)
    /// The lightest text used anywhere; still 4.5:1 on cards and fills.
    static let mutedHex: Shade = (0x6B6B74, 0xA1A1AA)
    static let muted = dynamic(mutedHex.light, mutedHex.dark)

    /// Behind white words, so it is about as dark in both.
    static let brandHex: Shade = (0x0F766E, 0x0F766E)
    static let brand = dynamic(brandHex.light, brandHex.dark)
    /// For thin or small things (progress, carets), where the button colour is too dark on black.
    static let accent = dynamic(0x0F766E, 0x2DD4BF)
    static let brandPressedHex: Shade = (0x115E59, 0x0B5F59)
    static let brandPressed = dynamic(brandPressedHex.light, brandPressedHex.dark)
    static let brandTextHex: Shade = (0x115E59, 0x5EEAD4)
    static let brandText = dynamic(brandTextHex.light, brandTextHex.dark)
    static let brandTintHex: Shade = (0xE3F6F3, 0x122B2A)
    static let brandTint = dynamic(brandTintHex.light, brandTintHex.dark)
    static let brandWashHex: Shade = (0xF4FBFA, 0x131F1F)
    static let brandWash = dynamic(brandWashHex.light, brandWashHex.dark)
    static let brandBorder = dynamic(0xB9E3DD, 0x21504C)

    static let recording = dynamic(0xE11D48, 0xFB5D7C)
    static let amberText = dynamic(0x92400E, 0xFCD34D)
    static let amberTint = dynamic(0xFFFBEB, 0x2A2213)
    static let amberBorder = dynamic(0xFDE68A, 0x54421A)
    static let redText = dynamic(0xB91C1C, 0xFCA5A5)
    static let redTint = dynamic(0xFEF2F2, 0x2C1719)
    static let redBorder = dynamic(0xFECACA, 0x5B2529)
    static let greenText = dynamic(0x047857, 0x6EE7B7)
    static let greenTint = dynamic(0xECFDF5, 0x13261F)

    static let cardRadius: CGFloat = 16
    static let innerRadius: CGFloat = 12
    static let sheetRadius: CGFloat = 24

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension View {
    /// White card, hairline border, faint shadow.
    func card(radius: CGFloat = Theme.cardRadius, fill: Color = Theme.card, border: Color = Theme.border) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill, in: shape)
            .overlay(shape.strokeBorder(border))
            .background(shape.fill(fill).shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
    }
}
