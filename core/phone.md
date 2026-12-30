# The phone without Swift

On Android the whole call runs in Blood: what `PhoneCall`, `PhoneAssistant` and the bridge did in Swift, and the shells around notes_flow,
lookups, topics, translations, pauses, names and labels. The rules stay in the files the Mac uses too. What is new is in `phone_*.blood`: the
texts, the requests, the saved calls and the sentences, which on the Mac are still Swift's.

## What crosses the border

One function takes an event and writes what to do (exports_phone.blood). Everything is bytes: UTF-8 JSON as before, in a small packed frame.

- In: a command, a piece of a reply, a saved call read from disk, how writing a file went, or only the time.
- Out: news for the screen, `ask` and `cancel`, a file to write or delete, and when to come back at the latest.

The commands, the news and the requests are those of the Swift bridge (Bridge.swift), so `SharedCall` looks the same to the rest of the app.
With each event come the monotonic clock and the time of day. At the start come 16 random bytes for ids, and the time zone with its changes of
offset, again whenever it changes. The API key and the network never come here: `ask` says which tools a run may have, and Claude.kt sends it.

## Who holds what

- **Blood**: the call going on, calls that still wait for their final notes, and every saved call as it is on disk.
- **C** (Android/core/phone.c): nothing. It copies bytes between Java arrays and the core, and checks for exceptions.
- **Kotlin** (PhoneCore.kt): the handle, its one thread, the timer and the files. Each saved call is written to a temporary file that is then
  renamed. A file that can't be read is counted, told of and never touched.

## Threads

One thread owns the handle and the files. Commands from the screen and replies from the network are put in its queue in the order they came, so
Android's main thread waits for nothing. News goes to the main thread.

## Traps

A step works on a copy of the state, and only a step that ends puts it in place. So the state before the event is the snapshot, and a trap
leaves it as it was. Saved calls and files of a call never change once they are in memory, so a copy of the state only has their handles.

1. The event is tried again, on the same state.
2. If that traps too, it is skipped, but never whole where words could be lost: a line is only added to the transcript, a tick only
   saves, and the end of a call saves it and says that it has no final notes, which the user can ask for later.
3. A saved call that traps while it is read counts as one that can't be read.

What a trapped step had allocated is lost until the app ends.
