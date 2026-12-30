/// `ClipCutter` for core-check.
public struct OriginalClips {
    private var cutter = ClipCutter()
    public init() {}
    public var hasSpeech: Bool { cutter.hasSpeech }
    public mutating func add(_ sound: [Float]) -> [(start: Int, samples: [Float])] { cutter.add(sound).map { ($0.start, $0.samples) } }
    public mutating func finish() -> (start: Int, samples: [Float])? { cutter.finish().map { ($0.start, $0.samples) } }
}
