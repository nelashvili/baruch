# The phone next to the Mac

What Baruch does on the Mac, and how far the phone is. "Same code" is the rules in `core/blood`; around them the Mac has Swift and the phone
has Blood (`core/phone.md`). The tests below were with the phone's Swift, before that. "Tested" means tried on a Pixel 10 Pro XL with Android 17 on 26 December 2026. Most of it was tried
with a stand-in app that plays made-up speech as the other side of an internet call, with the phone's own microphone silenced.

## The same

| On the Mac | On the phone | Tested |
|---|---|---|
| Live transcript, English and Hebrew, told apart whichever is picked for the notes | Parakeet for English, Whisper by ivrit.ai for Hebrew | Yes, 8½ minutes of recordings, and short made-up calls in both |
| Telling voices apart, and names from what is said | Same method, another copy of the model | Yes, two voices, English |
| Live summary, questions to ask, decisions | Same code | Yes |
| Suggested answers, by themselves or when asked | Same code. In the app and in a floating panel | Yes |
| Reading a call in the other language: the Translation tab, and translated questions | Same code, with Claude only | Yes, with typed talks in both directions, also with the network gone for 20 seconds |
| Looking things up on the web | Same code | Yes, with a typed talk |
| Looking in files and past calls | Same code, and a search through past calls that needs no account | Yes, with a typed talk |
| Names of a meeting's guests, from the calendar | Same rules, off until turned on | No |
| Briefing | Same code, with past calls and the phone's calendar | Yes, with a real meeting in the calendar |
| Final notes: summary, decisions, tasks with owners | Same code | Yes |
| Past calls: search, rename, share, delete | Same code | Yes |
| Microphone only | Same | No |
| Settings, and switches for one call | Same rows, plus the key, a spending limit, the panel and the tile. During a call they are in its menu, and a key added there works at once. The call keeps its own switches, and the panel and the Hebrew model hold from the next one on. Telling voices apart stops at once when it is turned off, and starts with the next call when it is turned on | Seen on the screen, and in the emulator during a call |
| Noticing that a call began or ended | A notification asks. When the call ends there is a countdown | Yes |
| Updating itself from GitHub | Installs when Baruch isn't in front, on Wi-Fi. Android may ask first | Yes, with a trial copy: by itself and with the button |
| Hebrew only for those who use it: a Hebrew keyboard or language, or picking Hebrew | Same rule. Without it the 1.6 GB model isn't downloaded, and after a call that had Hebrew in it Baruch offers it | No, only the rules, in unit tests |
| Private calls: the notes are written after the call by a model on the device, and nothing said leaves it | Gemma 4 E4B through LiteRT-LM, 3.5 GB, downloaded only when asked for. From 12 GB of memory: on less there is only the transcript. After a call of over 35 minutes a slow phone waits for its charger | Whole made-up calls in the emulator, with a stand-in for the model. Not the model itself in the app |
| Anonymous usage, about once a day | Same events and rules, sent from Kotlin | No, only in unit tests |
| Hidden from screen sharing | Android's own switch for it | Yes, app and panel, also when switched during a call |

## Different

- **Only Claude translates.** On the Mac, macOS takes over when Claude can't be reached. Android's own translator has no Hebrew (asked on this phone), so lines stay as they were said and are translated once Claude answers again. What still waits a few seconds after the call stays in the original.
- **Claude only**, with your own API key and a monthly limit. The Mac uses Claude Code, Codex, Antigravity or Copilot, which don't run on a phone.
- **Setup.** Developer options and wireless debugging, once. After a restart the phone needs Wi-Fi once before Baruch can hear calls.
- **A notification for each call that is over** names it, and a tap opens it. It isn't there while the phone is locked, because the name says what the call was about.
- **The sound of a call is on the phone's disk** during the call and for 10 minutes to 72 hours after it, as chosen in Settings. Until then it can be played, shared, saved, or kept for good. The Mac never writes it.
- **Deleting a call is for good.** The phone has no Trash.
- **Shared text** has English dates unless the notes are in Hebrew. A Mac can also write notes in other languages, with their dates.

## Missing

- **Accounts other than the calendar:** mail, Slack, Drive. On the Mac they come from Claude Code. Here each needs its own sign-in, which has to be registered with Google and Slack first.
- **Names from the tiles in Zoom and Meet, and slides on a shared screen.**

## Not known yet

- Whether the renewal every two days keeps Android from forgetting the connection.
- WhatsApp, Zoom and Google Meet calls with this version of the app.
- Bluetooth headsets, and how much battery an hour takes.
- Whether the connection to the phone survives developer options being turned off.
- Calls in Blood on a real phone. In the emulator, whole made-up calls work (`Android/whole-calls.sh`), calls saved by the Swift version open, and a call goes on being there when the app is killed in the middle of it. The lines were put in as text, so without sound.
- A full phone, on a real one. In the emulator, with made-up lines in place of the speech models, Baruch said so during the call and after it, went on running until there was room, saved the call and said that too, and "Update now" asked first.
- The notes of a private call on a real phone: the model on its graphics chip, its memory next to other apps, and that Android lets Baruch finish while the phone is locked. The code that runs the model wrote notes on a Mac, on the processor.
- Any phone other than this one.
