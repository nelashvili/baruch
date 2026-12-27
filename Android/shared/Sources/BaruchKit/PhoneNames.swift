import BaruchUI

/// In a file of its own, because BaruchNotes has a `TranscriptLine` too.
func isSurelyAnotherLanguage(_ text: String) -> Bool { BaruchUI.TranscriptLine.isSurelyAnotherLanguage(text) }
func isReserved(_ name: String) -> Bool { BaruchUI.TranscriptLine.isReserved(name) }
