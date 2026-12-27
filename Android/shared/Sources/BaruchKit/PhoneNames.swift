import BaruchUI

/// In a file of its own, because BaruchNotes has a `TranscriptLine` too.
func isReserved(_ name: String) -> Bool { BaruchUI.TranscriptLine.isReserved(name) }
