package com.elashvili.baruch

/** A call that is over. `isSaved` is whether anything of it is kept, and `isNamed` is false for a title that Baruch only made up. */
data class Over(val id: String, val isSaved: Boolean, val isWritten: Boolean, val title: String? = null, val isNamed: Boolean = false, val began: java.time.Instant? = null, val isPrivate: Boolean = false) {
    /** With the time where the title alone doesn't tell it from other calls. */
    val name get() = title?.let { if (isNamed || began == null) it else "$it, ${time(began)}" }
}

/**
 * Decides how long Baruch goes on once a call is over: until its notes are written, here or by Claude, and then until everything is saved, because
 * Android may end an app that does nothing, and what is only in memory would be lost. Times are in milliseconds while the phone is awake.
 */
class AfterCall {
    enum class Next {
        /** A call or its notes. The phone has to stay awake for it. */
        WORK,
        /** The model on this phone writes the notes of a private call. The phone has to stay awake for it, but the next call can begin. */
        WRITE,
        /** Only a call that couldn't be saved. The phone may sleep: it is tried again whenever it is awake. */
        SAVE,
        REST,
    }
    /** Calls whose notes are being written. */
    val writing = mutableSetOf<String>()
    /** Without a call there is nothing to go on with, whatever isn't saved. */
    private var isOn = false
    private var savesSince: Long? = null

    fun begin() { isOn = true; savesSince = null }

    fun next(isRunning: Boolean, hasUnsaved: Boolean, now: Long, writesHere: Boolean = false): Next {
        if (isRunning || writing.isNotEmpty()) return Next.WORK
        if (writesHere) return Next.WRITE
        if (isOn && hasUnsaved && now - (savesSince ?: now.also { savesSince = it }) < LONGEST) return Next.SAVE
        isOn = false
        return Next.REST
    }

    companion object {
        const val LONGEST = 60 * 60_000L

        /** What to say about the recording of a call that is over, or null if all of it is there or the user didn't ask to keep it. */
        fun lostSound(isWanted: Boolean, isThere: Boolean, hasFailed: Boolean): String? = when {
            !isWanted -> null
            !isThere -> "The recording couldn't be saved. The phone may be full."
            hasFailed -> "The recording ends before the call did. The phone may be full."
            else -> null
        }

        /** For a call that wasn't saved when Baruch was last heard of, and that a new Baruch doesn't have in memory. `isThere` is whether there is a file of it. */
        fun lost(isThere: Boolean): Pair<String, String> =
            if (isThere) "The end of this call may be missing" to "Baruch was closed before it could save all of it."
            else "This call couldn't be saved" to "Baruch was closed before it could save it."

        /** What to say of a call that is over, and what else. `recording` says when its sound goes, and `wait` how it is with the notes of a private call. */
        fun told(isWritten: Boolean, isUnsaved: Boolean, hasKey: Boolean, recording: String?, wait: String? = null): Pair<String, String?> = Pair(
            if (isWritten) "Your notes are ready" else if (isUnsaved) "The transcript isn't saved yet" else "The transcript is saved",
            listOfNotNull(
                if (isWritten && isUnsaved) "They aren't saved yet." else null,
                if (isUnsaved) "The phone may be full. Baruch keeps trying for as long as it runs." else null,
                if (isWritten) null else if (wait != null) wait else if (!hasKey) null else "The notes couldn't be written yet.",
                recording).joinToString(" ").ifEmpty { null })
    }
}
