# Who is speaking in "Them"

**Status (December 2026):** all three clues are in the app: voices (clue 3, FluidAudio CAM++ with `VoiceGroups`), tiles
(clue 1, `TileWatcher`) and names from talk (clue 2, `SpokenNames`). `SpeakerLabels` puts them together. Benchmarks:
`Tests/bench/voices.py` and `room.py`. On AMI, 88% of lines given a voice get the right one. Summed over a call, one
person's voice is alike at 0.97 or more, and two people in one room at 0.32 to 0.79. (Earlier numbers near 60% came from
clips cut at the wrong times: the line times count from the first word, the recordings start before it.)

Baruch hears two streams: the microphone ("Me") and the meeting app's audio ("Them", a mix of everyone else).
Goal: show each Them line under the right person's name when there is evidence, otherwise "Speaker 2", "Speaker 3"…,
and never guess a name.

## Three clues

**1. Screen (best, live).** Meet and Zoom mark the person talking: an outline on their tile, with their name written
on it. Baruch already captures the meeting window (ScreenWatcher) and reads text with Vision (TextReader). About once
a second while Them is talking, find the outlined tile and read the name in it (`ActiveSpeaker` in BaruchScreen is a
first prototype), then attach the name to the Them line whose time span covers that moment. A reading counts only if
the same name is seen in at least two frames during the line, and the name must not be the user's own. When the
window isn't visible, the layout has no tiles (screen share, speaker view with no outline) or two tiles are outlined,
this clue says nothing.

**2. Talk (works anywhere, slower).** People say names: "I'm Dana", "Rafi, can you…", "thanks, Dana". `SpeakerNamer`
in BaruchNotes sends the labelled transcript and the participant list to Claude (the user's `claude` CLI), which may
name a label only with evidence of three kinds: *introduced*, *called_next* (addressed, and this voice answered),
*named_after* (thanked or answered by name right after speaking). Then code checks every piece of evidence: the name is
really written in the cited line, the line is where its kind says (the voice spoke right after / right before it), the
name is on the participant list (a name not on it only by self-introduction), nobody else expected is called the same, it isn't the user's name, and a voice
needs its own introduction or two separate lines naming it. One mention is not enough: in the benchmark it raised
correct lines from 29% to 38% but wrong ones from 0% to 3.3% (for example "…Genevieve?" answered by Poppy).

**3. Voice (groups, no names).** Clues 1 and 2 name *moments*; voice groups spread a name over all lines of the same
person. macOS has no speaker identification API (the macOS 27 SDK's Speech and SoundAnalysis have nothing for
speakers or diarization). The practical native route is a small speaker-embedding model in CoreML: compute one
embedding per Them line (lines are already cut into clips), and cluster them online by cosine distance; a new voice
starts a new group. Them is already separate from Me, so we need clustering of clips, not full diarization with
overlap detection. Options, in order:
- **FluidAudio** (Swift package, Apache 2.0, FluidInference): CoreML pyannote segmentation + WeSpeaker ResNet34
  embeddings on the Neural Engine, with streaming and offline diarization and plain embedding extraction. Models come
  from Hugging Face (FluidInference/speaker-diarization-coreml), roughly tens of MB. Recommended: use only its
  embedding model plus our own clustering per line. Needs approval before adding the dependency and downloading.
- Convert WeSpeaker/3D-Speaker ourselves with coremltools (one-time, offline) and bundle it: no new dependency, more
  work, same quality.
- sherpa-onnx (C++ with Swift bindings, ONNX Runtime): works, but brings a large C++ runtime into the app.
Nothing was downloaded for this round.

## How they combine

Each Them line gets a voice label from clue 3 ("Speaker A"). Without clue 3, every run of Them lines is its own label,
which makes clue 2 nearly useless (1.3% of lines named in the benchmark) but still safe (0% wrong).

1. Screen readings name individual lines directly (strongest, they are what the meeting app itself says).
2. A voice group takes a name when its lines carry screen readings that agree (say 2+ lines, 80%+ of the readings), or
   when clue 2 names it. If screen and talk disagree, the group stays unnamed.
3. A name can belong to one group only, unless each group independently has the evidence (a voice split in two).
4. Clue 2 runs again over the whole call each time notes update and once at the end; screen readings run live.
5. Unnamed groups show "Speaker 2", "Speaker 3"… in order of first speaking (`SpeakerNamer.displayNames`).

## UI

- Each Them line shows the speaker's name (or "Speaker N") instead of "Them", in the live panel and the saved call.
- A name chosen by Baruch shows its reason on hover ("introduced herself at 10:02", "highlighted on screen").
- Click a speaker name to rename it, or to pick from the participant list; this renames the whole voice group across
  the call, the transcript in the saved Markdown and the action item owners. A name the user gave is never overridden
  by later clues. "Not one person" splits a line out of its group.
- Notes and summary prompts get the named transcript, so action items can say who will do what.

## Benchmark (Tests/bench/speakers.py)

AMI Meeting Corpus meetings with true speakers per line; names come from the self-introductions in each series'
first meeting. 20 meetings, 5,622 Them lines, participant list = the other people's names, user = the Me speaker.

| Voice groups | Rule | Correct | Wrong | Unnamed |
|---|---|---|---|---|
| perfect (true speakers) | checked, as shipped | 29.1% | 0.0% | 70.9% |
| perfect | one mention is enough | 38.4% | 3.3% | 58.3% |
| perfect | Claude alone, no checks | 39.3% | 3.3% | 57.3% |
| none (each turn alone) | checked, as shipped | 1.3% | 0.0% | 98.7% |

Kick-off meetings, where everyone introduces themselves, are named 100%; later meetings of the same people only 3.9%,
because names are rarely said. So clue 2 is a safe complement; for most calls clue 1 has to do the naming.

The kept replies can be checked again after a change to the rules, without asking Claude: `speakers.py --recheck`. With the comparison of names
described below, every number in the table stayed the same. These meetings are in English, so that only shows that nothing got worse.

## Where names go missing

From the code, made-up cases and the benchmark. Baruch has no recordings of real Meet, Zoom or Teams calls with names yet, so what this does
in real calls isn't known.

| Where | What happened | Now |
|---|---|---|
| Few names are said | 3.9% of lines named in later AMI meetings | The same |
| No list of who is expected: the Mac app has no field for it | A name counts only when introduced | Guests from the calendar, if the user turns that on |
| Hebrew speech, list in Latin letters, or the reverse | Any two names passed as one: "אני דנה" with only Omri listed was Omri. With several listed, nobody was named | Compared by sound (`NameSoundsInSwift`, `name_sounds.blood`) |
| Two people expected with the same first name | The one Claude picked | Nobody |
| "Dana Levi" was said, and Omar Levi or Dana Cohen is listed | Passed, by the other word | Not them |
| A Hebrew name on a tile | Vision reads no Hebrew (macOS 27.2). It made Latin letters of it, the same ones each time, so two readings agreed: נועם was "DVI" | No name. A few real ones are lost too, such as "Jo" |
| The name's label in the right corner, as may be in a Hebrew window | Another text could be nearer | Both bottom corners are looked at, and only the bottom quarter |
| Teams | No outline is known, so no name from tiles | The same, see below |

**Two names in two scripts.** Hebrew leaves out most vowels. Only an "a" or "e" may be missing in the Hebrew word; every other vowel has to be
there, and names that don't follow this (כהן, משה) are in a list. `NameSoundsTests` holds about a hundred names against each other. The only
ones taken for another are those Hebrew itself writes alike: אורי is Uri and Ori, מיה is Mia and Maya. If both are expected, neither is named.

**Teams** is left out. We found no reliable description of how it marks who is speaking today: users describe a purple ring, a blue frame and a
glow, from different years, and purple is also the colour of its buttons and selections.

**Guests from the calendar** (`CalendarGuests`) are likely names, not participants: they are kept apart from `participants`, go only into the
request for names, and need the name to be said just so, not only alike.

**What needs recordings:** windows of Meet, Zoom and Teams with someone talking, also in Hebrew and with Hebrew names, for the outline's colour,
the corner of the label and what Vision makes of it; and Hebrew calls in which names are said, for how recognition spells them and how much the
calendar helps.

## Several people in one room

**With the user.** The microphone has its own voice tracker. The user is the voice like the stored one (`MyVoice`, learned
from calls they took alone); without it nobody is named, because the voice heard most was often someone else. Another
voice is a person in the room after 20 s of speech, if it is clearly unlike the user (under 0.6). Clips heard while the
other side was loud are skipped, since they may come from the speakers. Notes see "In the room (Dana)".

**On the other side.** A tile name shared by a room goes with the person: "Dana · Board Room". It counts as a room when it
is named like one, or its voices are clearly two people or were given different names.

Limits: people with similar voices stay "Me" or share a voice; a person in the room is "Me" for their first 20 s of
speech, then their earlier lines are relabelled; a stored voice was only tested within one recording, not across
microphones. Neither kind of room was tried on a real call yet.
