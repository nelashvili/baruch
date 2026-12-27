// The Mac's log. On Android nothing is written: what goes wrong is told in the app.

public struct Logger: Sendable {
    public init() {}
    public func error(_ message: Message) {}
    public func notice(_ message: Message) {}
    public func info(_ message: Message) {}

    public enum Privacy: Sendable { case `public`, `private` }
    public struct Message: ExpressibleByStringInterpolation, Sendable {
        public init(stringLiteral value: String) {}
        public init(stringInterpolation: Interpolation) {}
        public struct Interpolation: StringInterpolationProtocol {
            public init(literalCapacity: Int, interpolationCount: Int) {}
            public mutating func appendLiteral(_ literal: String) {}
            public mutating func appendInterpolation(_ value: @autoclosure () -> some Any, privacy: Privacy = .private) {}
        }
    }
}
