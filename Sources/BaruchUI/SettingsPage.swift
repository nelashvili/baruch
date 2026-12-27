import SwiftUI

/// The parts of the Settings window. As high as they are, and scrolling only where the screen is too small for that.
public struct SettingsPage<Content: View>: View {
    private let most: CGFloat?
    private let content: Content
    @State private var height: CGFloat = 0

    /// `most` is for tests; otherwise the screen says how much fits, less the title bar.
    public init(most: CGFloat? = nil, @ViewBuilder content: () -> Content) { (self.most, self.content) = (most, content()) }

    public var body: some View {
        let limit = most ?? (NSScreen.main?.visibleFrame.height ?? 800) - 40
        ScrollView {
            VStack(spacing: 0) { content }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 440, height: height == 0 ? limit : min(height, limit))
        .background(Theme.window)
    }
}
