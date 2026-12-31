# The phone without Swift

On Android the whole call runs in Blood: what `PhoneCall`, `PhoneAssistant` and the bridge did in Swift, and the shells around notes_flow,
lookups, topics, translations, pauses, names and labels. The rules stay in the files the Mac uses too. What is new is in `phone_*.blood`: the
texts, the requests, the saved calls and the sentences, which on the Mac are still Swift's.

## What crosses the border

`baruch_phone_step` takes an event, and `baruch_phone_out` gives what to do now (exports_phone.blood). Everything is bytes: UTF-8 JSON as
before, in a small packed frame.

- In: a command, a piece of a reply, a saved call or the voice file as read from disk, how writing or deleting a file went, or only the time.
- Out: news for the screen, `ask` and `cancel`, files to write or delete, and when to come back at the latest.

The commands, the news and the requests are those of the Swift bridge (Bridge.swift), so `SharedCall` looks the same to the rest of the app.
With each event come a clock that never goes back and the time of day. At the start come random numbers for ids, and the time zone with its
changes of offset, again whenever it changes. The API key and the network never come here: `ask` says which tools a run may have, and Claude.kt
sends it. Only phone_asks.blood can make one, and one that searches the web only from a `WebQuery` (core/refused). One with
`isLocal` is for the model on the phone and never goes to the web.

## Who holds what

- **Blood**: the call going on, calls that still wait for their final notes, and every saved call as it is on disk.
- **C** (Android/core/phone.c): nothing. It copies bytes between Java arrays and the core, and checks for exceptions and traps.
- **Kotlin**: PhoneCore.kt has the handle and the files, CallCore.kt the thread and the timer. Each file is written under another name, brought
  to the disk and then renamed. A saved call that can't be read is counted, told of and never touched. One that couldn't be written is in
  `World.unsaved`, and is written again as it is then: every 30 seconds, when it is opened or changed, and with each save while the call goes on.
  Or with the command `saveAgain`. The `calls` news lists them as `unsaved`, and `done` waits for the last write and says `isUnsaved` if that failed.
  It also has the call's title and beginning, for its notification. Android stops all threads of an app that does nothing, so OverNotes.kt has it
  woken every quarter of an hour while something isn't saved.

## Threads

One thread owns the handle and the files. Commands from the screen and replies from the network are put in its queue in the order they came, so
Android's main thread waits for nothing. News goes to the main thread. Saved calls are read when there is nothing else to do.

## Traps

A step works on a copy of the state, and only a step that ends puts it in place. So the state before the event is the snapshot, and a trap
leaves it as it was. Saved calls and files of a call never change once they are in memory, so a copy of the state only has their handles.

PhoneCore tries an event up to four times, each time with more care:

- **0 and 1**: all of it.
- **2**: only what mustn't be lost. A line is added to the transcript, a tick saves and rests for two seconds, and the end of a call saves it and
  says that it has no final notes, which the user can ask for later. A reply counts as one in the wrong format, a saved call as one that can't
  be read, and news waits for the next change. What the user turned off is off, and names the user gave are on the lines. What was due when it
  trapped is put off, so that the rest has its turn.
- **3**: as 2, but nobody waits any more for a reply that traps even so, and a call that can't even be saved is over all the same. That is tried
  once more two seconds later.

After that the event is skipped. What a trapped step had allocated is lost until the app ends.

What a careful step left out is made good with the next events, one thing at a time and up to three times each (phone_care.blood): settings, the
translation, the notes if there is a key, and lines that only the transcript has. **The final notes cover every saved line:** if the notes lack one
when the final ones begin, those are written from the saved call, as for one from before, without the briefing. Notes of nothing, when something was
said, count as not written. A start of another call ends one whose end was skipped.

What isn't made good, because the user sees it and can do it again, or because it is little:

- An answer, a lookup, an update of the notes, a translation, sharing or the writing of final notes that was asked for in a step that trapped.
- A new name in notes that were already written, or were just being written.
- The names and final notes of a call whose end trapped, until the user asks for the notes, what its translation still lacked, what it taught of the user's voice, and
  its line in the usage.
- The final notes on their way for a call that is deleted: the AI finishes them, and nobody gets them.
- An event that trapped all four times. For a line that is the line, for a start the call, and for a time zone the right times until it changes again.

## Private calls

One with `isPrivate` at its `start`, or after the command `makePrivate`, for which there is no way back. While it goes on nothing is asked for it. After
it a model on the phone writes the final notes (phone_private.blood), with the words and limits of `core/fixtures/private-notes.json`
(private_notes.blood), which the Mac follows too.

- **One gate:** every request goes through `Session.send`. For a private call it only lets through what `Ask.on_phone` made, which has `isLocal` in its
  JSON, and it lets that through for no other call. It goes by the session and by the saved call.
- **Nothing is queued:** a private call with lines, no final notes and no failure is one that waits (`waitsForModel`). Its notes begin when
  `hasLocalModel` is true and no call goes on, one request at a time over all calls. A call that starts, a model that goes or a call that is deleted
  ends the request.
- **Finished parts are kept,** because Android may end the app after a few minutes: `privateParts` in the call's file has the notes of each part and of
  each group that was merged, in order, with a fingerprint of the lines, names, language and splitting. If that still fits, the next start takes them
  as if they had just come and goes on from there. Otherwise it begins again. They are in no news, search or sharing, and go with the final notes.
- **After a failure** of the same request twice, only `writeNotes` or the next start of the app tries again, and after failures in two runs of the app
  (`privateFailures`) only `writeNotes`. Each try has another `attempt`, or the model would answer the same.
- **Traps:** beginning them is tried three times and then counts as failed. The transcript is in its file before any of this.
- `done` comes once the call is saved, and `notesWritten` when the notes are there.
- `World.earlier_calls` leaves private calls out, so no AI gets one as an earlier call.

## Compared with Swift

`Android/shared/record` runs the Swift bridge on a Mac with a made-up AI and clock, and records whole calls: `core/fixtures/phone-calls.jsonl`,
or as many as you like made up by chance. `PhoneCallsTest` does them again with the real core and compares everything that comes out. Of 900 more made
up by chance, about 855 came out the same. A few of the others are different ones each time Swift is recorded, because its order within an instant is
chance. What differs:

- The order of things that are due in the same millisecond, and what follows from it.
- Whether the recorder still found the transcript that an `ask` names, before Swift deleted it.
- When the next call begins or the time is up, Swift sometimes asked for names and called that off at once. Blood doesn't ask.
- The phone's own time zone counts. What a problem in the log or a failed write says is worded differently.

## The way back

`./gradlew -PcallsInSwift` after `Android/shared/build.sh` builds the app with the Swift bridge, from `Android/app/src/swift`. Both read and write
the same files. Without it the build fails if there is a Swift library in the APK.
