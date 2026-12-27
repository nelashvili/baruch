# Baruch

A live notetaker for calls on your Mac. Baruch listens to the meeting app you're using and your microphone, and writes down who said what. It works with Zoom, Google Meet, Teams, Slack or anything else, because it uses the Mac's sound instead of joining the call as a bot.

**[Download Baruch for Mac](https://github.com/nelashvili/baruch/releases/latest)** · [How to install it](#install) · [Baruch for Android](#on-android)

**During a call,** Baruch sits beside the meeting. It suggests an answer to what you were asked, and shows facts it found in your email and earlier calls, with their sources:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-question-dark.png">
  <img src="docs/images/readme-question-light.png" width="1120" alt="A video call with Baruch in a strip at its right. It answers a question about the price per seat, and a card About this call shows three facts with the email or call each came from.">
</picture>

**After it,** you get a summary, the action items with who does what by when, and the decisions:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-notes-dark.png">
  <img src="docs/images/readme-notes-light.png" width="1120" alt="The meeting has ended, and Baruch shows its notes beside it: a summary, four action items with owners and due dates, and two decisions.">
</picture>

Both pictures show Baruch's own window beside a drawn meeting, with an invented call. The facts need Claude Code with your accounts connected.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. On the [latest release](https://github.com/nelashvili/baruch/releases/latest), under **Assets**, download the file ending in `.dmg`.
2. Open it and drag **Baruch** onto **Applications**.
3. Open Baruch from Applications. macOS says it was downloaded from the internet: click **Open**. The app is signed and notarized by Apple.
4. Allow the microphone, and the recording of the screen and system audio, when macOS asks. Baruch uses the second one to hear the others on the call. If you missed it, turn Baruch on in **System Settings > Privacy & Security**, then quit Baruch and open it again.
5. For notes and answers, install one of these and log in to it: [Claude Code](https://code.claude.com/docs/en/setup), Codex CLI, Antigravity CLI or GitHub Copilot CLI. [Notes and answers](#notes-and-answers) has the details. "About this call" needs Claude Code.
6. Click **Start listening**. Baruch finds the app your call is in; to choose another, use the menu under that button.

Baruch updates itself. It looks for a new version on GitHub at every start and once a day, checks that it is signed by the same developer and notarized by Apple, and restarts into it when you aren't using it: right after a start, or when no window is open and nothing is typed for the next call. It never does so by itself during a call. **Update automatically** in Settings turns this off; **Check now** is there too.

Version 0.3 and earlier can't do this. To update those, quit Baruch, download the new version and drag it onto **Applications** again, replacing the old one. Your saved calls stay.

## On Android

Baruch also runs on an Android phone, by itself: it doesn't need the Mac. It works with phone calls, and is built to hear WhatsApp, Zoom and Google Meet too. When a call begins, a notification asks whether to take notes.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-android-call-dark.png">
  <img src="docs/images/readme-android-call-light.png" width="360" alt="Baruch on a phone during a call with a bank. The bank asks how much is left on a home loan and at what rate, and Baruch suggests an answer with both numbers.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-android-notes-dark.png">
  <img src="docs/images/readme-android-notes-light.png" width="360" alt="The notes after the call: a summary, action items with owners and due dates, and the decision.">
</picture>
</p>

The call in the pictures is made up, and so is the bank.

**You need** a phone with Android 14 or later and a processor from about 2022 on, 5 GB of free space, and Wi-Fi for setting up. It was tested on one phone, a Pixel 10 Pro XL with Android 17. Notes and answers need your own [Claude API key](https://platform.claude.com/settings/keys): you pay Anthropic for what you use, a few dollars for an hour of talk, and Baruch stops at the monthly limit you set. Without a key you get the transcript only.

1. On the phone, open the [Android releases](https://github.com/nelashvili/baruch/releases?q=android) and download the newest `Baruch-….apk`. The one with `-update` in its name is for updates.
2. Open it. Android asks once whether your browser may install apps: allow it.
3. Open Baruch and follow its steps. Android doesn't let apps hear calls, so Baruch gets that access through **Developer options**, and the steps show how. It takes about five minutes, plus a 2.4 GB download of the speech models.

After a restart, the phone needs Wi-Fi once before Baruch can hear calls. It connects by itself.

Baruch updates itself on the phone too. It looks for a new version at every start and once a day, and installs it on Wi-Fi about a minute after you leave the app, but not by itself during a call or with something typed or added for the next one. Android asks once whether Baruch may install apps, and may ask again before an update. **Update automatically** in Settings turns this off.

**Privacy.** Sound is turned into words on the phone and never leaves it. The recording of a call stays on the phone for 10 minutes after it, or up to 72 hours if you choose so in Settings, and is then deleted unless you tap **Keep it**. With a key, the words go to Anthropic. In many places you must tell the others that you take notes, and need their agreement to record.

**Another language.** With a key, you can read an English call in Hebrew, or a Hebrew call in English, in the **Translation** tab. It appears when someone speaks the language you didn't pick. With **Automatic**, tap **Translate** during the call. Claude does it, so each line to translate goes to Anthropic. **Translate with Claude** in Settings turns it off.

**Not there yet:** email, Slack and Drive (the calendar and past calls are), and names read from the Zoom or Meet window. [Android/PARITY.md](Android/PARITY.md) compares the two apps.

## Why "Baruch"?

Baruch ben Neriah (ברוך בן נריה) was the scribe of the prophet Jeremiah. In chapter 36 of the Book of Jeremiah, the prophet dictates and Baruch writes every word on a scroll. The king burns the scroll, so Baruch takes a new one and writes it all down again, with more added.

That's the job here: listen, write it down faithfully, and don't lose it.

## Build it yourself

You only need this to change Baruch or run the newest code. It takes macOS 26 or later and Xcode 27 or later.

```sh
./build.sh
open build/Baruch.app
```

The first time, macOS asks for permission to use the microphone and to record the screen and system audio. Click **Start listening**. Baruch finds the app your call is in; to choose another, use the menu under that button.

The build uses your Apple Development certificate if you have one, so macOS remembers those permissions between builds. Set `SIGN_IDENTITY` to choose another.

To make a signed and notarized DMG for other Macs, run `./release.sh 0.2` with the new version. The top of that file says what it needs. It publishes nothing. The build is for Macs with Apple silicon. It also makes a ZIP that installed copies update from; both belong on the GitHub release. `./downloads.sh` shows how often each file was downloaded, with updates apart from new installs.

For the Android app you need its SDK with the NDK, JDK 21, and [Swift](https://www.swift.org/install/) with its SDK for Android, at the version in `Android/shared/build.sh`:

```sh
cd Android
speech/fetch.sh && shared/build.sh
./gradlew installDebug
```

`Android/release.sh 0.1` makes a signed APK, and a second copy of it for updates. The top of that file says what it needs. It publishes nothing.

## With only the microphone

For people talking in one room, choose **Microphone only** in the menu under **Start listening**. If you don't want to allow recording the screen and system audio, **Start with the microphone only** works without it, but on a call with headphones the others aren't heard. Listening goes on until you stop it.

Baruch then tells people apart by voice alone. A line is "Me" only if Baruch knows your voice (see [Who is speaking](#who-is-speaking)); the rest are "Speaker 2", a name that was said, or "Someone". If it doesn't know your voice, nothing is credited to you by voice, and answers come only when you ask for one, because the question may have been yours.

## Notes and answers

Choose **Claude Code** (default), **Codex CLI**, **Antigravity CLI** or **GitHub Copilot CLI** under **Notes and answers** before starting a call. Baruch remembers your choice. For Codex, use a recent CLI and run `codex login` in Terminal. Baruch also checks for the CLI bundled with ChatGPT or Codex on macOS. For Antigravity CLI, install `agy` and run `agy login` in Terminal. For GitHub Copilot CLI, run `npm install -g @github/copilot`, then `copilot login`, and let it save the login in the Keychain. A login of GitHub's other command, `gh`, isn't used.

With Copilot, everything during a call uses GPT-6 Luna, or Copilot's own choice (`auto`) if your plan doesn't offer that model, as on Copilot Free. The final notes always use `auto`. An hour's call makes one to a few hundred requests, which count toward your plan; on older plans billed by premium requests, each one counts as a request.

To test with a sample transcript, run `swift run notes-demo transcript.txt --provider codex`, `--provider agy` or `--provider copilot`. Codex answers appear when complete; the others stream answers as they arrive.

## Languages

English and Hebrew, both transcribed on your Mac. Baruch recognizes which one is spoken, also when it changes during a call. The language you pick is what the notes are written in: with **Hebrew** or **English** always that one, and with **Automatic** the one most of the call is in. Suggested answers and questions are always in the language being spoken, since you say them aloud.

During a call, **Summary**, **Transcript** and **Translation** (⌘1, ⌘2, ⌘3) are tabs under the suggested answers. The Translation tab appears once someone speaks a language other than the one you picked: with **Hebrew** picked, an English call can be read in Hebrew, with the original small below each line, and the other way around. A line is translated once it is finished, and so are the question you were asked and those under **You could ask**, each with its translation below it. With **Automatic**, nothing is translated until you click **Translate** and choose a language, and that is for that call only. Translations are saved with the call; what isn't translated within a few seconds after the call ends stays in the original. What you copy, email or export has the original words.

With **Claude Code** as your provider, Claude Haiku translates: each line and question to translate goes to Anthropic during the call. In small tests on invented lines, judged by another Claude model, it got the meaning wrong far less often than macOS, but it still slips, mostly on idioms. At list prices that is about 6 or 7 cents for an hour of talk; with a Claude plan it counts toward your usage instead. To keep translation on your Mac, turn off **Translate with Claude** in **Settings** (⌘,).

With other providers, with that setting off, and whenever Claude can't be reached, macOS translates, on your Mac and without the internet once it has the languages; if they are missing, the tab offers to download them. Idioms and jargon can come out wrong, so check the original before you rely on a detail. This was tried on macOS 27.2. Hebrew needs an engine that Apple added for apps in macOS 26.4; where macOS can't translate Hebrew, there is no Translation tab.

Apple's built-in engine is the default. After installing, Baruch asks whether you want a better Hebrew model:

```sh
brew install whisper-cpp   # then click "Download Hebrew model" (1.6 GB)
```

Words wrong, on 20 recordings per language of people reading aloud ([FLEURS](https://huggingface.co/datasets/google/fleurs)). It's a small test, and real calls are harder:

| Engine | English | Hebrew |
|---|---|---|
| Apple (default) | 9% | 41% |
| Whisper tuned for Hebrew by [ivrit.ai](https://huggingface.co/ivrit-ai) | – | 17% |

On ivrit.ai's [public 5-minute benchmark](https://huggingface.co/datasets/ivrit-ai/turbo-benchmark), a two-person podcast interview, Baruch's Hebrew gets 2.8% of words wrong, and about half of those are spellings such as ד"ר for דוקטור. Giving Whisper the participants' names as a hint made it worse (3.5–4.1%), because it dropped lines, so Baruch doesn't do that.

## Briefing before the call

With Claude Code selected, Claude may spend up to a minute looking things up with the connectors you already set up in Claude Code, such as your calendar, mail, Slack or Drive: the meeting, recent threads with the people on it, related documents. It may also read files on this Mac, except folders with keys and passwords. Its short briefing helps the answers during the call. Only tools whose names show they read are allowed; anything named for sending, creating, changing or deleting is refused, and so are web search, fetching web pages, file edits and shell commands. Live answers don't use tools, so they stay fast. There is no briefing when **Proactive mode** or **Look things up** is off in **Settings** (⌘,). To turn off only the briefing:

```sh
defaults write com.elashvili.baruch briefsBeforeCall -bool false
```

Then quit and reopen Baruch.

## Looking things up during a call

There are two ways, and both show a card with a few facts, each with where it's from: Baruch looks something up when it comes up, and it brings up by itself what helps with the call as a whole.

### When something comes up

When someone asks something, or you or anyone else says they'll check or find it, Baruch may look it up while you go on talking. A small model without tools gets what was just said, with the last minutes and your background to understand it, decides whether looking it up would help, and writes a short query. A second run gets that query, and a card shows one to three lines, each with where it's from. Later answers use them. Questions from others count as well as yours. **Look it up** (⌘K) does it at once for whatever was just said, and also says when nothing was found.

| | Your accounts | The web |
|---|---|---|
| Claude Code | yes | yes |
| Antigravity CLI | no | yes |
| Codex CLI | no | no |
| GitHub Copilot CLI | no | no |

- **Your accounts** means the connectors you set up in Claude Code and the files on this Mac, under the same rules as the briefing: only tools whose names show they read, listed anew for each lookup, and no web.
- **The web** means a search and nothing else: no opening of pages, no connectors, no files, no commands. That run gets the query only, never the transcript. For something that comes up, the two are never in one run.
- A kind is off where a test with the real program couldn't show that a run is held to it. Codex's search tool also opens pages. The connectors of Codex and Antigravity CLI couldn't be tried without real accounts or changed settings. Copilot runs without the user's connectors, and offered no search of its own on the plan it was tried with.
- One of these at a time, up to 25 seconds, and at most 12 by themselves in a call. They stop when the call ends.

### What the call is about

With Claude Code, Baruch also works out what a call is about, without a question and without anything filled in, such as the plans your architect owes you, the next round with a company or the daily. Every half minute at most, when there was enough new talk, a model without tools (Sonnet) gets what was said since the last time and its own short summary of what came before. If something from before the call would help, a side agent looks for it while the call goes on, for up to 75 seconds, and a card shows up to four facts. A call without such a history shows nothing. There is no limit on how many topics a call can have; one that was looked up comes up again only if the talk needs something new about it, such as the web, or if the first try failed.

- **It looks** in your accounts and files as above, in the notes of your last 20 calls, and, if **Search the web too** is on and the talk names a company or other public name, on the web. If you have to present yourself, it also looks for your CV. The transcripts of those calls are put in temporary files that only you can read, while it runs. They are removed when it ends or Baruch quits, and after a crash the next time Baruch looks for its assistant.
- **It gets** the topic, your name, the participants if an app that embeds Baruch gave them, what the cards already show and the notes of those earlier calls, never the transcript of this one.
- **Accounts and the web are in one run here**, unlike for something that comes up. It can only read and search: the connectors' tools are allowed one by one, by name, and others are refused when they are called. There is one gap: a connector that was slow to start has tools Baruch couldn't list. One of those is refused too, unless a rule in your own Claude Code settings allows it and its name has no word such as send or delete. Baruch stops the run if Claude Code gives it a built-in tool it shouldn't have, such as a shell. But that an email, a file or a past call can't get something private into a search rests on its instructions (search only for the public name of the organisation, and never for anything else it read), not on a lock. It may read your accounts first, because a name heard on a call is often clear only from there. Turn **Search the web too** off, and it has no web.
- **It costs** more than the rest: about half a dollar a topic at API list prices with many connectors, or that much of your plan's limits.


What was found is saved with the call under **Looked up during the call**, apart from the notes, because nobody said it. It is in the saved Markdown file, but not in what you email, copy or share. Turn lookups, or only those on the web, off in **Settings** (⌘,), or for one call only in its **…** menu. The next call follows Settings again.

After updating one of the programs, `Tests/lookup-lock.sh claude`, `agy` or `codex` checks the limits with the real one and made-up accounts. `Tests/lookup-lock.sh side` checks the side agent alone, also with an email that asks it to search the web for a secret.

`Tests/decision-check.sh all` plays 17 made-up moments, in English and Hebrew, through the choice of where to look, and counts needless lookups, missed ones and wrong queries. Each takes one short request. Add a model, such as `Tests/decision-check.sh all sonnet`, to try another one for that choice; the app itself uses Haiku with Claude Code. `Tests/matter-check.sh all` does the same for telling what a call is about, with made-up openings of calls; `BARUCH_MATTERS_MODEL=haiku` tries another model than Sonnet.

## Files for a call

Give Baruch a contract, an offer or your notes, and it looks in them when the talk needs it. Before a call, click **Add…** under **Files**, drop files on the window, or write a path in the background notes, such as `~/Documents/Renewal offer.pdf` or a `file://` link; Baruch adds it when you stop typing. During a call, use the paper clip or drop them.

What is found shows as a card with the file and the page, heading or line, and **Look it up** covers files too. The parts of your files that match a question also go with it, so the first answer can already use them. This works with every provider, also with **Look things up** off, because you added the file to be used. Taking a file away also takes away what was found in it. After the call the files are gone, and the next call starts without any.

- PDF with text, Word (.docx), RTF, Markdown and other plain text, in any language. A scanned PDF has no text to read, and Baruch says so.
- Up to 10 files, each up to 50 MB and 2 million characters, about 700 full pages. A longer one is refused, not cut.
- Of files that don't fit in a request, Baruch picks the parts that share the most words with what is looked for: up to 24,000 characters for a lookup and 6,000 for an answer. It matches words, not meaning, so in a long file it can miss a passage that uses other words or another language.
- A file in a place that holds keys or passwords, such as `~/.ssh`, is never read, also not through a link to it.

`Tests/lookup-lock.sh file claude`, `agy`, `codex` or `copilot` checks this in one request with a made-up file.

## Who is speaking

The meeting app's sound arrives as one mix, so Baruch tells people apart in three ways:

- **Voice, on your Mac.** A small voice model ([FluidAudio](https://github.com/FluidInference/FluidAudio)'s CAM++, downloaded the first time, about 30 MB) sorts the other side's speech into voices, shown as "Speaker 2", "Speaker 3".
- **Tiles, on your Mac.** In Meet and Zoom, while someone on the other side is talking, Baruch takes a picture of the meeting window about once a second, in memory only, and reads the name on the outlined tile. A voice takes that name once two readings agree. A line whose own readings disagree with its voice's name shows what the screen showed, or no name. In a browser this only happens on a tab that looks like a meeting.
- **Names said aloud.** While a voice has no name and the talk may contain one ("thanks, Dana", "Rafi here"), Baruch asks your selected provider who is who, at most every 90 seconds and less often when it brings nothing. A name counts only if the words back it up.

Two kinds of shared rooms are handled:

- **People in the room with you** are heard on your microphone. Once Baruch knows your voice, it shows their lines as "Dana (in the room)" instead of "Me", and the notes don't take their words for yours. It learns your voice from the first call in which yours is nearly the only one on the microphone for a minute or more, so take one call alone first, with a meeting app: with only the microphone it can't know whose voice it hears.
- **A meeting room on the other side** has one tile for everyone in it. When the tile is named like a room, or its voices are clearly different people, lines are shown as "Dana · Board Room" or "Speaker 3 · Board Room".

On a podcast from YouTube (clean audio), voices were split correctly: Jason's 6 lines as one voice, and Sacks's 21 lines as another, starting right after Jason handed over to him. On a council meeting recorded in Zoom gallery view, the presenter was named on all 22 of his lines, and the chair on hers. One line was labelled wrong, where speech recognition joined one person's question to the other's answer. When the tile readings disagreed, a speaker stayed "Them". On 8 recordings of 5 [AMI](https://groups.inf.ed.ac.uk/ami/corpus/) meetings, from headsets and from a microphone on the table, 88% of the lines given a voice got the right one; 40% of lines, mostly very short, got none. (An earlier version of this page said about 60%; that test cut the audio at the wrong times.) With three people sharing one microphone, about half of the others' lines were marked as someone in the room and the rest stayed "Me"; 3 to 5% of the user's own lines were marked as someone else. This scores the voice sorting on cut-out lines, not the live app, and the settings were chosen on the same recordings, so expect somewhat less on your calls. Turn it off with `defaults write com.elashvili.baruch tellsVoicesApart -bool false`.

For names said aloud, on 20 AMI meetings with the voices already told apart, 29% of lines were named correctly and none wrongly; most of those meetings have no introductions. See [docs/speakers.md](docs/speakers.md).

## Privacy

To look for updates, Baruch asks GitHub for its list of releases, at every start and once a day. GitHub sees your IP address and that it was Baruch asking. Nothing about you or your calls is sent. **Update automatically** in Settings turns it off.

Audio is transcribed on your Mac, and voices are told apart there too. Translations are made there too, unless Claude Code is your provider: then each line to translate, and each question asked or suggested, is sent to Anthropic, which **Translate with Claude** in Settings turns off. The audio isn't uploaded or saved to disk, and neither are the pictures of the meeting window used to read names. To tell you from people in the room, Baruch keeps a description of your voice (192 numbers, no audio) in `~/Library/Application Support/Baruch/my-voice.json`; it never leaves your Mac, and you can delete it. Transcripts and notes are saved in `~/Library/Application Support/Baruch/Calls` until you delete them, which moves them to the Trash. For notes and answers, Baruch sends transcript text, call context and any included slide images to your selected provider. Codex runs in ephemeral mode. Antigravity CLI saves every conversation, so Baruch deletes each of its own right after the answer; if Baruch quits or crashes in the middle of one, that copy stays in `~/.gemini/antigravity-cli`. Baruch refuses every tool to Antigravity CLI, so it can't read or change files; `Tests/agy-lock.sh` checks that against the version you have. It gets the text of slides, not the pictures. GitHub Copilot CLI also saves every conversation, and by default copies it to your GitHub account. Baruch turns the copying off and gives each request a temporary folder of its own, removed right after the answer; if Baruch quits or crashes in the middle of one, the folder is removed the next time Baruch looks for its assistant. Copilot gets no tools; `Tests/copilot-lock.sh` checks that against the version you have. On the Free, Pro and Pro+ plans, GitHub [may use what is sent to Copilot to train its models](https://blog.github.com/news-insights/company-news/updates-to-github-copilot-interaction-data-usage-policy/) unless you turn that off in [your Copilot settings](https://github.com/settings/copilot); GitHub's announcement doesn't mention the CLI by name. Baruch removes temporary slide files after each request. With Claude Code, the optional briefing and the lookups during a call can also read connected services and local files as described above; what they read goes to Anthropic, like the transcript.

Files you add are read on your Mac and kept in memory for that call only. The parts that matter for a question or a lookup go to your selected provider, a short file as a whole, in requests without tools. Their text is never part of a web search or of a lookup in your accounts; the choice of where to look sees the file's name, length and language, and which words of the talk are in it. The saved call keeps the names of the files and the facts found, not the files. A path in the background notes stays there as text, so it is saved and sent with them. Only paths you write yourself are opened, never one from the call or from what was looked up.

A web search sends its query to your provider and the search service it uses. For what a call is about, the side agent writes it, in a run that can also read your accounts, files and past calls: see [What the call is about](#what-the-call-is-about). Otherwise the query is written from the transcript and your background, by a model told to leave private details out. Baruch refuses these queries, and a name it would give the side agent to search for, when they have an email address, a link or a long number. It doesn't check the searches the side agent then makes, and it can't recognise every private detail, so turn **Search the web too** off for calls where that matters. Because anyone on a call can ask a question, others can set off a lookup in your accounts, and what they talk about can too. Only you see the result, unless your screen shows it.

Baruch's own windows are left out of screen sharing, recordings and screenshots. Its menu bar icon still shows. This was checked on macOS 27.2 with Apple's screen capture and `screencapture`, not on macOS 26 and not in each meeting app, so try it with yours before you rely on it. A camera or someone beside you still sees the screen. To show the windows, for example to take a screenshot of Baruch, turn off **Hide from screen sharing** in **Settings** (⌘,).

With Codex, Baruch turns off every feature it knows to bring tools, connectors of your ChatGPT account included. Versions of Baruch before this left those connectors within Codex's reach while it read a call.

Tell people when you're taking notes of a call; in some places the law requires it.

## Testing without a call

`Tests/fake-call.sh` starts a stand-in meeting app that plays one side of a conversation, feeds the other side from a file, and prints the transcript:

```sh
./build.sh
Tests/fake-call.sh english them.wav me.wav 30
```

## How well the live help works

`Tests/bench/run_replay.sh` plays real conversations through the live notes at twice their speed, several at once, and scores what showed up: whether an answer to a question for you was on screen before you started replying, whether answers went to questions that weren't for you, and whether a Claude judge finds them useful. The conversations are public: meetings from the AMI corpus and conversations from YouTube, kept out of the repository. On 8 of them, about 3 hours in all, each change was measured against the version before it:

| Change | Before | After |
|---|---|---|
| Answers stay open while you reply: answers that folded away while you were still replying | 34 | 0 |
| Skip what others on the call ask each other: answers to questions that weren't for you | 16 | 8 |
| Answers on screen before you replied, over both changes | 47 of 97 | 48 of 97 |

Most of the rest were missed because you replied within 2.5 seconds of the question, too soon for any help. The judge's grades vary from run to run, so they guide the work but don't decide it. A separate set of conversations, never used for tuning, is run to check that the changes hold beyond these 8. A full run costs about $19 at API list prices, through your own Claude plan.

## License

[MIT](LICENSE)
