# Recorded cases

What the Swift code does today, written by that code, so that its port to Blood can be held to the same. Every call, name and file in them is made up.

```sh
swift test --filter Recorded                       # checks that all of this still holds
RECORD_FIXTURES=1 swift test --filter Recorded     # writes the files again, then checks them
```

What is ported is checked three times: in Blood, in Swift, and with a core that fails, when Swift has to give the same.

`THOROUGH=1 swift test --filter BothLanguages` compares the two languages on many thousands of random texts, and a plain `swift test` on a few.

Write them again only when the behavior was meant to change, and read the difference. To add a case, add it to the list in its test.

## The files

| File | Lines | Written by | What |
| --- | --- | --- | --- |
| `prompts.jsonl` | 363 | `RecordedPrompts` | Every prompt and every fixed instruction, over all languages and options |
| `notes.jsonl` | 222 | `RecordedNotes` | Transcript lines, the memory, the JSON in a reply, the replies with notes and hints, corrections, the notes as Markdown |
| `speaker-names.jsonl` | 547 | `RecordedNames` | `SpeakerNamer`: folding, likeness and checking of names. `Renaming` |
| `speaker-labels.jsonl` | 397 | `RecordedLabels` | `SpeakerLabels`, `GivenNames`, `SpokenNames`, `MyVoice.learned` |
| `lookups.jsonl` | 701 | `RecordedLookups` | Facts, decisions, topics, cues, private queries, the briefing, translated lines |
| `files.jsonl` | 224 | `RecordedFiles` | `CallFile`, `CallFiles`, `FileIndex` |
| `requests.jsonl` | 555 | `RecordedRequests` | Models, limits, failures, `RequestPauses`, `RequestTally` |
| `notes-flow.jsonl` | 64 | `RecordedFlows` | `NotesFlow`: whole calls as the events that `CallNotes` tells it, and what it says to do after each. 24 are of one situation each, and 40 are made up at random |
| `usage.jsonl` | 81 | `RecordedUsage` | What `Usage` and `CallTally` tell. The word `SECRET` is in what goes in and must never be in what comes out |
| `saved-calls.jsonl` | 271 | `RecordedCalls` | Saved calls: every older version of the file, writing, names, search, sharing, `EarlierCall`, `CallLibrary` |
| `lookup-flows.jsonl` | 207 | `RecordedLookupFlows` | Made-up calls for `CallLookups`, in a format of its own |
| `translations.jsonl` | 300 | `RecordedTranslations` | Made-up calls for `LineTranslator`, in the same format |
| `jargon.jsonl` | 1,072 | `Tests/bench/jargon/record.py` | Tech words in Latin letters: made-up lines and what becomes of them, and replies of the AI with what is taken of them. From the Python that was measured, not from Swift, which has none |
| `phone-calls.jsonl` | 22 | `record.sh`, see below | Whole calls on the phone, everything that goes in and out of the bridge |
| `question-detector.jsonl` | 3,594 | `RecordedQuestions` | `QuestionDetector`, in a format of its own |
| `voice-groups.jsonl` | 105 | `RecordedVoices` | `VoiceGroups`, in a format of its own |

## The format

One case on each line: `{"call":"wordCount","in":…,"out":…}`. `call` is what was asked, and the test shows which function that is and what each field means. `out` has everything it gave.

- Keys are sorted, "/" is not escaped, and what is nil is left out. When all of the result is nil, `out` is `null`.
- Times are in seconds since 1 January 2001, UTC, as Swift writes them. Only `pauses` counts from its own start.
- A UUID is its number: line 7 is `00000000-0000-0000-0000-000000000007`, or in `speaker-labels.jsonl` just `7`. A voice there is `them:2` or `me:1`.
- An error is `{"kind":"failed","reason":"overloaded","words":…}`, and for a limit also `reset` and `limit`.
- `zone` is the time zone of the Mac for that case. Without it, it is Asia/Jerusalem. The region is always `en_US`, and the interface English.
- A case of `notesFlow`, `pauses`, `given`, `spokenNames`, `library` and `problems` is a series of steps on one object, with what came of each.

Compare bytes, not strings: in Swift é is equal to e + ◌́.

`lookup-flows.jsonl` has a `script` on each line, whose `steps` are what is said, how much time goes by and what the AI replies, and in `came` what was new after each step: the requests with what is in their prompts, those called off, what happened behind them, and last what is on screen. The scripts called "random" were made up by chance, by what was waiting for an answer. `FLOWS=5000` with `RECORD_FIXTURES=1` makes more of them. They are from before the decisions moved to Blood, but for "found in the accounts, then asked for again twice": the same fact was on two cards then. `translations.jsonl` is alike, all made up by chance, and each line of the call is just its number. When it was recorded, languages were asked about in the order in which they came up, where before it was any order.

`phone-calls.jsonl` is written by `Android/shared/record/record.sh`: the phone's Swift bridge on the Mac, in a time of its own, with an AI that is made up. Each line is a call, or a few, from its script or made up by chance. `log` has what went in (`perform`, `reply`) and what came out, each with the half second it was at: `ask` and `cancel` for the AI, the news for the screen (of `live`, `lines`, `calls` and `report` only the fields that changed), and each `file` as it was written. `texts` has the instructions and schemas, which `ask` names by their place. Ids that the bridge made up are numbered. It is reproducible to the byte.

The two older files have an object with its own fields on each line, with `null` written out: `question-detector.jsonl` has `text`, `language`, `userName` and the `question` found, `voice-groups.jsonl` has `settings`, `clips` with the `voice` each got, and then all `voices` and what each number stands for now (`current`).

## What is not in them

- Whatever waits for an AI: `core/async-parts.md`.
- **What the Mac does and the port would get as input:** the language of a file (`language` in the cases), the text of a PDF or Word file, other encodings than UTF-8, a file's permissions.
- Texts that say when a limit ends, which are told from now, such as "It resets in 2 hours".
- Numbers that no reply has, such as `1e+0000000001`, which Foundation refuses in JSON and the port reads.
- A search that ends in ß or a ligature. Foundation takes the ß for any s and the ﬁ for any f, and the port wants all of it: "ß" finds "Straße" and "STRASSE", and not "Stadt".
- What came out differently from one run to the next: see "Order".

## Traps

### Time
- `lookupPrompt`, `matterPrompt` and `CallTally.values` ask for the time themselves. The port should get it as input. For the two prompts the test checks that they wrote the present time, and then puts that of the case in its place.
- In prompts the offset has no colon, `+0200`, and is `Z` for UTC, whose identifier Swift gives as `GMT`. `EarlierCall` and file names have the local time without a zone.
- `TimeZone.current` and `Calendar.current` don't follow the same settings: `NSTimeZone.default` changes only the calendar. The test sets `TZ` and resets the system's zone, which changes both. That is for a whole process, so each test runs in one of its own.
- A transcript line after midnight is a day later. An hour that the change to summer time skips becomes the next one that exists.
- Dates and lengths of time in the shared texts come from ICU, in the language of the notes: a narrow no-break space (U+202F) before AM and in Russian before г., a no-break space in French, "at", "um", "às". **Another version of ICU can write them differently, Android's included.** The port should leave these to the system. `zh_Hant_TW` calls itself `zh_TW`.
- Minutes are rounded half to even: 90 s and 150 s are both 2 min, and 59 min 30 s is 1 hr.

### Region
- A number inside a text for the interface is written as in the region: "Speaker 1,234", "page 1,234".
- Lists of people are joined by the region's rules: "Maya, Tom, and Dana".
- **A Hebrew name in an English text gets invisible marks around it** (U+2068 and U+2069, twice): "Call with ⁨⁨דנה⁩⁩". They end up in titles, and so in files, emails and file names.
- `RequestPauses` compares the names of models by the region's rules.

### Unicode
- Lengths and cuts are in characters as people see them (grapheme clusters): `prefix(200)`, 1,200 for a part of a file. An emoji with a skin tone and a job is one.
- `==`, `contains`, `hasPrefix`, `Set` and dictionaries take é and e + ◌́ as the same. The text itself stays as it was.
- What is trimmed: also a no-break space, U+0085 and the ideographic space. Lines end also at U+2028, U+0085, VT and FF, and `\r\n` is one character, so splitting at `"\n"` doesn't find it.
- Lower case without folding: ß is not ss, and İ becomes i + ◌̇, which `FileIndex` splits into two words. `SpeakerNamer.fold` does fold: ß is ss, ﬁ is fi, й is и, half-width katakana is full-width. Ł, Ø, Æ, Đ, Þ and ı stay.
- Search ignores case and marks (`range(of:options:)`): "strasse" finds "straße", "istanbul" finds "İstanbul". That is a third set of rules.
- ' and ’ are not the same everywhere. ’ and ׳ split a name and ' doesn't; "I'm" is a hint of a name and "I’m" isn't.
- `isNumber` is also ٣, ½, ² and Ⅷ. In `isPrivate`, `\d` finds ٣ and ３ too, but reading an excerpt's number takes only 0 to 9.

### Order
- A dictionary and a set come in another order in each run. Where that shows, the test sorts: `unnamed`, `rooms`, `roomVoices`, the list of common words, the files of a folder. Keys of saved calls come in any order.
- `Renaming`: of two longer names around the place, the longest counts, and of equally long ones the one that starts first in the text. Before the port, that differed between runs.
- `FileIndex.scores` adds up in the order of a dictionary, so the last digits vary: compare to nine places. `RequestTally.total` adds prices the same way.
- `max(by:)` takes the first of equals. Calls that began at the same time: a new one goes before the other.

### JSON
- Sorted keys are in the order of their bytes: `B`, `Z`, `_`, `a10`, `a9`, `b`, `é`.
- Swift writes whole numbers without ".0" (`600`), large ones as `1e+21`, `-0` for minus zero, and a `Float` with as few digits as tell it from its neighbors (`0.9864308`). Saved calls have "/" as `\/` and U+2028 as it is.
- The reader is lenient: a comma after the last item is fine, of two equal keys the first counts, `1.0` is a whole number, and unknown fields are skipped.
- A saved call can't be read at all without one of its first fields, or with a language it doesn't know. The file is then left alone and counted in the problem that the user sees.
- A dictionary with keys other than texts and whole numbers would be written as a list, in any order. None is written today.

### Numbers
- Likeness of voices is in `Float`, added up from the first number to the last. The limits (0.5, 0.6, 0.65, 0.85) are compared with `>=`.
- Vectors of different lengths have likeness -1, and one of zeros has 0.
