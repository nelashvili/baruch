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
sends it. Only phone_asks.blood can make one, and one that searches the web only from a `WebQuery` (core/refused).

## Who holds what

- **Blood**: the call going on, calls that still wait for their final notes, and every saved call as it is on disk.
- **C** (Android/core/phone.c): nothing. It copies bytes between Java arrays and the core, and checks for exceptions and traps.
- **Kotlin**: PhoneCore.kt has the handle and the files, CallCore.kt the thread and the timer. Each file is written under another name, brought
  to the disk and then renamed. A saved call that can't be read is counted, told of and never touched. One that couldn't be written is in
  `World.unsaved`, and is written again as it is then: every 30 seconds, when it is opened or changed, and with each save while the call goes on.
  Or with the command `saveAgain`. The `calls` news lists them as `unsaved`, and `done` waits for the last write and says `isUnsaved` if that failed.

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
  be read, and news waits for the next change.
- **3**: as 2, and if a reply traps even so, the final notes that waited for it have failed.

After that the event is skipped. What a trapped step had allocated is lost until the app ends.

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
