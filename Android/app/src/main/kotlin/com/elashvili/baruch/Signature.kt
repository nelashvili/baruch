package com.elashvili.baruch

/** The end of notes that are copied, shared or emailed: where they come from. Not in saved files. A private call doesn't tell that Baruch was there. */
object Signature {
    private const val WORDS = "Scribed by Baruch"
    private const val HOME = "https://github.com/nelashvili/baruch"

    fun text(notes: String, isPrivate: Boolean) = if (isPrivate) notes else "$notes\n$WORDS: $HOME\n"

    /** Inside of what the notes are in, so it is on the same side as they are, also in Hebrew. */
    fun html(notes: String, isPrivate: Boolean) = if (isPrivate || !notes.endsWith(END)) notes else "${notes.removeSuffix(END)}<p><a href=\"$HOME\">$WORDS</a></p>$END"
    private const val END = "</div>"
}
