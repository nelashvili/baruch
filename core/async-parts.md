# The parts that wait

What the parts of the shared Swift that ask an AI, and wait for it, do today. They are not among the recorded cases: their design will change. This is what the new one has to keep. All of them run on the main actor, except the two that only wrap an assistant. Lengths of text are in characters.

What was checked, for each: the code and the tests as they were on 29 December 2026, with the security fixes. "Gap" is something that no test holds today.

## CallNotes

**In:** lines (`add`, `mayBeUser` for one that may be the user's), names and new names for speakers, the slide on screen, the briefing, more background, the configuration, and an assistant. **Out:** `notes`, `answers`, `currentAnswerID`, `notesError`, `pause`, `usage`, and from `finish` the final notes.

| Request | When | Waits at most |
| --- | --- | --- |
| Notes | every 60 s in the apps (120 s if not told), or by hand | 60 s + 1 s for each 500 characters, up to 180 s |
| Answer | at once, for a question or by hand | 40 s |
| Hints | 7 s after the last ones, once 6 new words were said | 40 s |
| Final notes | from `finish` | 240 s + 1 s for each 500, up to 600 s |

- **Notes.** One update at a time. By itself it skips up to two times in a row when there are under 40 new words. A failed update leaves its lines for the next. What piled up goes in pieces of at most 12,000, oldest first, and stops at the first piece that fails.
- **Answers.** A detected one stays hidden until the reply is more than `[skip]` and has two words. It starts again, with the same id, when the question goes on (within 15 s, and the line starts within the time the last one takes at two words a second, plus 2 s), when someone else speaks within 3 s while it is hidden, or when the user speaks while it is hidden. An answer on screen stays until the new one is whole.
- **Stepping back.** After the user said more than 3 words and then the others more than 3, unless its hints are followed.
- **Hints.** End on `[done]`, or after 3 failures in a row.
- **Quiet.** Nothing starts by itself. An automatic update and hidden answers are called off; an answer on screen is finished.
- **The end.** `end`, once the last line is in: no more live notes, hints or lookups, also while the final notes wait for the last names or never come. Answers on their way are finished.
- **Final notes.** `finish` first cancels all else. One more try after 5 s if the failure `mayPass`. They count as asked by hand, so a pause doesn't hold them up. Can be called again after a failure. If they would lack a line of the saved call (`covers`), they are written from that instead.

**Must hold**
- A cancelled run touches nothing, though the new one has the same id.
- A name changed during a run is put into its reply too: notes, memory, titles, final notes.
- A line that comes late (`answersWithin`) gets no answer, but is in the notes.
- The briefing is kept apart from the background, so that no prompt that can lead to a web search has it.
- Text of the call never goes into `instructions`, which others on the Mac can see, only into `prompt`.

**Tests:** `CallNotesTests`, `CallMemoryTests`, `SlowCallTests`, `theNotesBeingWrittenGetTheNameToo`, `briefingGoesAfterTheBackground`, `answersUseTheBriefingOnceItIsAdded`.

**Since then** it runs on a state machine: `NotesFlow.swift`, and the same in `notes_flow.blood`. Events and the time go in, what to do comes out, and every request has its own number. `CallNotes` keeps the texts, runs the requests and the timer, and shows the result. Whole calls are recorded in `notes-flow.jsonl`. After each event the state is saved in memory, so that a failure of the core loses nothing (`KeptNotesFlow`, `FlowTrapTests`). The gaps that were listed here have tests: `FinalNotesTests`, `NotesFlowTests`, `WholeCallTests`, `aReplyThatComesAfterTheCallChangesNothing` and `threeFailuresInARowEndTheHints`.

## CallLookups

When to ask, for what and where is decided in `lookups.blood`, what the call is about in `topics.blood` and which fact is on which card in `cards.blood`. `LookupFlow` and `TopicFlow` have the same in Swift, which answers when the core fails. The state is with the Swift side and goes to the core with each event, so a trap loses nothing. `CallLookups` keeps the texts, writes the prompts, and sends the requests. What they bring never goes to the two flows, only which request had something, and for the web whether the name is right.

**In:** each finished line, what the talk was (`conversation`, the last 4,000), where it may look (`allowed`, and `files`), earlier calls, `lookUpNow`. **Out:** `shown`, `ended`, the usage, and for tests a trace.

**One lookup.** A line with a cue, or one that touches on a file (at most every 20 s), waits 1 s. Then a small model without tools decides where to look and for what (at most 10 s), and one run looks there. All of it has 25 s, the accounts' list of tools at most 10 s of that. One at a time; of the lines that come meanwhile the latest counts, unless it is 20 s old. At most 12 by themselves in a call, 3 facts each. What was looked up already isn't again, except by hand.

**What the call is about.** With 30 new words and 30 s since the last check (120 s once there were 3 topics), a small model says it (25 s). A new topic gets a run in the accounts (75 s with everything, the list of tools at most 25 s), which can bring 4 facts, and then maybe one on the web, with 2 more. At most 3 topics. One that failed or was called off gets one more try, at a later check with nothing new. Whatever fails stays unseen. Unread talk is cut to 6,000.

**Called off by:** the end of the call, turning a kind off, taking a file away (only a search in the files), going quiet (not what the user waits for), and `lookUpNow` (what runs by itself).

**Must hold**
- **Nothing read in the accounts reaches a web query.** From the run in the accounts the web run gets only yes or no (`WEB: yes`); its query was written before, from the talk alone.
- **Nothing from a file reaches any other run** but the answers: not the decision (which sees names, and words of the talk that are in the file), not the accounts, not the web.
- **What was found, and the briefing, stay out of the prompts that write a query:** `lookupPrompt` and `matterPrompt`. The run in the accounts may know the briefing.
- A run has only the tools of its kind, and the web run only search. The list of tools is asked for anew for each run.
- A query that looks private (`isPrivate`) is not sent to the web.
- What was turned off meanwhile is not used, also when the reply is already on its way.
- A fact from a file goes when the file goes. What was found stays after `stop`.
- A request that doesn't end is given up 5 s after its time. An assistant ends its own, which also tells whether to leave the AI alone. What comes later is dropped.
- Asked for once more, a fact comes back in place of the card it was on.
- One held back by a pause doesn't count and isn't a failure. A failed choice does count, or it could fail all call long.
- The transcripts of earlier calls are files only while the run that reads them goes on, also after a crash or quitting. A call deleted meanwhile isn't used.

**Tests:** `RecordedLookupFlows` (whole calls, step by step, also with a core that traps at each reply, and for each request what it may know), `FlowsInBothLanguages`, `lookups_tests.blood`, `topics_tests.blood`, `LookupTests`, `LookupTimeTests` (with the time in the test's hands), `LookupLockTests`, `MatterTests`, `CallFileTests`, `SlowCallTests`. For the first three rules: `WholeCallTests`, which puts a different secret in each source and checks every request of a call, `theWebGetsOnlyTheQueryAndTheAccountsOnlyWhatItTakesToFindIt`, `aNameTheAccountsDontConfirmIsNotSearchedFor`, `theTextOfAFileNeverReachesTheOtherRuns`, `whatIsInAFileStaysOutOfTheSideAgent`, `whatWasFoundStaysOutOfTheNextCheck`, `briefingStaysOutOfLookupAndMatterPrompts`.

## LineTranslator

What comes next, and when to ask about a language, is decided in `translations.blood`, with `TranslationQueue` as the same in Swift. As for the lookups, the state is with the Swift side. Lines, questions and languages are numbers there, and `LineTranslator` keeps the texts and sends the requests.

**In:** finished lines with their language, lines from before, the questions on screen, lines that are gone, `downloaded`. **Out:** `lines`, `questions`, whether a language is missing or can't be translated.

- One text at a time: questions, then new lines in order, then earlier ones, newest first.
- At most 20 s for each. The second failure leaves the original for good.
- Text that nobody can translate now waits for a download or another translator, and new talk then goes ahead of it.
- `finish(within:)` looks every 50 ms whether all lines are done (5 s at the end of a call). It doesn't wait for a download.
- `start` throws everything away, also what comes late for the last run. `stop` keeps what is translated.

**Must hold:** of answers about a language that overlap, the one asked for last counts. A line that is gone gets no translation. A text that never comes back doesn't hold up the rest.

**Tests:** `RecordedTranslations` (whole calls, step by step, also with a core that traps at whatever comes during a translation), `TranslationsInBothLanguages`, `translations_tests.blood`, `LineTranslatorTests`.

## CallTranslator

**In:** the assistant of the call (`use`), whether it may (`allow`), a text. **Out:** the translation, by the AI or else by macOS, and why the AI failed (at most 10 kept, until asked for).

- 5 s for a line. After 2 failures in a row the AI rests 120 s (20 s on the phone); at a limit, or when it isn't there or signed in, at once and for 600 s.
- A failure, a pause or a rest always leads to macOS. A pause isn't a failure.

How long the AI rests is in `rests.blood`, with `TranslationRests` in Swift.

**Must hold:** the line is tagged as text to translate and can't close its tag. Nothing is made ready for a call that is over. A reply that says more than the line isn't shown.

**Tests:** `CallTranslatorTests`, `LineTranslationTests`.

## PausingAssistant

When to pause is `RequestPauses`, which takes the time as input and is recorded in `requests.jsonl`. What is left is the wrapper: it finds the model and whether there are tools, starts the request or fails with `AssistantPaused`, and sees how it ends.

**Must hold**
- The end is noted before the reply is passed on, because whoever waits for it stops listening then.
- Cancelled, or timed out with less than 10 s: says nothing about the AI. A reply in the wrong format: it works.
- `onChange` comes from any thread, and only when the pause changed.
- Ending the stream cancels the request below it.

**Tests:** `PauseTests` (the rules), `SlowCallTests`, `theFinalNotesAreTriedDuringAPause`, `translationWaitsWithEverythingElse`, `lookupsHeldBackByAPauseDontCount`. Two requests that end at the same time, and that `onChange` doesn't come without a change: `PausingAssistantTests`.

## Smaller ones

- **SpokenNames:** asks for names after 90 s, then twice as long each time it brings nothing new, up to 360 s, with at least 4 new lines and some hint of a name, over the last 150 lines. At the end once more. Each request at most 300 s. Its result for given replies is recorded; **gap:** the intervals.
- **Briefing:** 60 s in all, a third of it for the list of tools, and at least 20 s for the run. No tools, no briefing. `BriefingTests`.
- **CallLibrary.writeNotes:** deleting the call stops it; a new name is put into what comes; the title changes only if nobody gave one. `deletingStopsTheWritingOfNotes`, `renamingOrDeletingWhileNotesAreWritten`, `notesNameACallOnlyIfTheUserDidNot`.
- **CountingAssistant:** a request counts when it is sent, also if it is cancelled. Recorded, but for cancelling: `oneThatIsCancelledCountsAndReallyEnds`.

## For the redesign

- What is still in Swift reads the real clock, and `lookupPrompt`, `matterPrompt` and `CallTally.values` ask for the time themselves. With the time as input, all of this can be recorded as `RequestPauses` is.
- What differs between Mac and phone is only the length of the translator's rest and who else can translate.
